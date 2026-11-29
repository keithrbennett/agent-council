# frozen_string_literal: true

# Runs the Rakefile's ci task against a fake `gh`, first on PATH, which
# records each call's arguments, one line per call, in the file GH_ARGS
# names, answers `gh run list --commit` with the RUNS environment variable
# for HEAD's commit, OTHER_RUNS for OTHER_SHA's, and no runs for any other,
# answers
# `gh run list --branch` with MAIN_RUNS for main and BRANCH_RUNS for any
# other, and answers `gh run view --log-failed` as LOG says: "ok" prints a
# log, "empty" prints nothing (as gh does for a cancelled run), and "fail"
# exits 1. A fake `git` beside it gives GIT_BRANCH as the current branch
# ("HEAD" for a detached HEAD) or fails to when it's empty, fails `git rev-parse HEAD` as git does in a
# repository with no commits when NO_HEAD is set, and passes everything
# else to the real git.
require 'spec_helper'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

RSpec.describe 'rake ci' do
  let(:project_root) { File.expand_path('..', __dir__) }
  let(:bin_dir) { Dir.mktmpdir('agent-council-rake-ci') }
  let(:gh_args_path) { File.join(bin_dir, 'gh_args.txt') }
  let(:head_sha) { `git -C #{project_root} rev-parse HEAD`.strip }
  let(:gh_calls) { File.readlines(gh_args_path, chomp: true) }
  # Not in this clone: a shallow one, as CI's is, may have no commit but
  # HEAD's, and the fallback's must differ from it.
  let(:other_sha) { 'a' * 40 }
  let(:real_git) do
    ENV.fetch('PATH').split(File::PATH_SEPARATOR).map { |dir| File.join(dir, 'git') }
      .find { |path| File.executable?(path) }
  end

  before do
    File.write(File.join(bin_dir, 'gh'), <<~SH)
      #!/bin/sh
      echo "$*" >> "$GH_ARGS"
      if [ "$1 $2" = "run view" ]; then
        case "$LOG" in
          fail) echo "log not found" >&2; exit 1 ;;
          empty) exit 0 ;;
          *) echo "log of run $3"; exit 0 ;;
        esac
      fi
      case "$*" in
        *"--branch main "*) printf '%s' "$MAIN_RUNS" ;;
        *"--branch "*) printf '%s' "$BRANCH_RUNS" ;;
        *"--commit $HEAD_SHA "*) printf '%s' "$RUNS" ;;
        *"--commit $OTHER_SHA "*) printf '%s' "$OTHER_RUNS" ;;
        *) printf '[]' ;;
      esac
    SH
    File.write(File.join(bin_dir, 'git'), <<~SH)
      #!/bin/sh
      if [ "$*" = "rev-parse --abbrev-ref HEAD" ]; then
        [ -n "$GIT_BRANCH" ] || exit 128
        echo "$GIT_BRANCH"; exit 0
      fi
      if [ "$*" = "rev-parse HEAD" ] && [ -n "$NO_HEAD" ]; then
        echo HEAD
        echo "fatal: ambiguous argument 'HEAD': unknown revision or path not in the working tree." >&2
        echo "Use '--' to separate paths from revisions, like this:" >&2
        exit 128
      fi
      exec '#{real_git}' "$@"
    SH
    File.chmod(0o755, File.join(bin_dir, 'gh'), File.join(bin_dir, 'git'))
  end

  after { FileUtils.rm_rf(bin_dir) }

  def run(id, workflow, conclusion, event: 'push', status: 'completed', created: '2026-01-01T00:00:00Z')
    { 'databaseId' => id, 'workflowName' => workflow, 'event' => event, 'status' => status,
      'conclusion' => conclusion, 'url' => "https://example.test/runs/#{id}", 'createdAt' => created }
  end

  # [output (stdout and stderr together), exit status]
  def rake_ci(runs, log: 'ok', branch: 'main', main_runs: [], branch_runs: [], other_runs: [], no_head: false)
    env = { 'PATH' => "#{bin_dir}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}",
            'RUNS' => JSON.generate(runs), 'LOG' => log, 'GH_ARGS' => gh_args_path,
            'GIT_BRANCH' => branch, 'MAIN_RUNS' => JSON.generate(main_runs),
            'BRANCH_RUNS' => JSON.generate(branch_runs), 'OTHER_RUNS' => JSON.generate(other_runs),
            'NO_HEAD' => no_head ? '1' : nil, 'HEAD_SHA' => head_sha, 'OTHER_SHA' => other_sha }
    output, status = Open3.capture2e(env, RbConfig.ruby, Gem.bin_path('rake', 'rake'), 'ci',
      chdir: project_root)
    [output, status.exitstatus]
  end

  it 'passes when every run passed, showing one line per workflow and event' do
    output, status = rake_ci([run(1, 'CI', 'success'), run(2, 'Security', 'success')])
    expect(status).to eq(0), output
    expect(output).to match(%r{^  CI \(push\)\s+success\s+\S+/runs/1$})
      .and match(/^  Security \(push\)\s+success/)
  end

  it "asks gh for the runs of HEAD's full commit ID, with the fields it reads, naming it as git does" do
    output, = rake_ci([run(1, 'CI', 'success')])
    expect(output).to start_with("CI for #{`git -C #{project_root} log -1 --format='%h %s'`.strip}\n")
    expect(gh_calls).to eq(["run list --commit #{head_sha} --limit 100 " \
      '--json databaseId,workflowName,event,status,conclusion,url,createdAt'])
  end

  it 'counts neutral and skipped runs as passing' do
    output, status = rake_ci([run(1, 'CI', 'neutral'), run(2, 'Security', 'skipped')])
    expect(status).to eq(0), output
  end

  it "judges each workflow by its newest run, so an older failure doesn't count" do
    output, status = rake_ci([run(1, 'CI', 'failure'),
      run(2, 'CI', 'success', created: '2026-01-02T00:00:00Z')])
    expect(status).to eq(0), output
    expect(output).to match(%r{^  CI \(push\)\s+success\s+\S+/runs/2$})
    expect(output).not_to include('runs/1')
  end

  it 'fails when a push run failed, though a later scheduled run of the workflow passed' do
    output, status = rake_ci([run(1, 'Security', 'failure'),
      run(2, 'Security', 'success', event: 'schedule', created: '2026-01-02T00:00:00Z')])
    expect(status).to eq(1)
    expect(output).to include("Security (push) failed jobs' logs:", 'log of run 1', 'Failed: Security (push)')
    expect(gh_calls.last).to eq('run view 1 --log-failed')
  end

  it 'fails a cancelled run, pointing to it when gh shows no failed job logs' do
    output, status = rake_ci([run(1, 'CI', 'cancelled')], log: 'empty')
    expect(status).to eq(1)
    expect(output).to include('CI (push): no failed job logs to show', 'https://example.test/runs/1',
      'Failed: CI (push)')
  end

  it 'names both the failed and the unfinished runs, pointing to a run whose logs gh cannot fetch' do
    output, status = rake_ci([run(1, 'CI', 'failure'), run(2, 'Security', nil, status: 'in_progress')],
      log: 'fail')
    expect(status).to eq(1)
    expect(output).to include('CI (push): no failed job logs to show', 'Failed: CI (push)',
      'Not finished: Security (push)')
  end

  it "fails with git's reason, without its usage advice, when HEAD has no commit" do
    output, status = rake_ci([], no_head: true)
    expect(status).to eq(1)
    expect(output).to include("Can't find HEAD's commit: fatal: ambiguous argument 'HEAD'")
    expect(output).not_to include("Use '--'")
    expect(File).not_to exist(gh_args_path)
  end

  context "when HEAD's commit has no runs" do
    let(:other_short) { other_sha[0, 7] }
    let(:commit_query) do
      "run list --commit #{other_sha} --limit 100 " \
        '--json databaseId,workflowName,event,status,conclusion,url,createdAt'
    end
    let(:passed) { [run(1, 'CI', 'success')] }

    def branch_query(name) = "run list --branch #{name} --limit 1 --json headSha,createdAt"
    def newest_run(sha = other_sha) = [{ 'headSha' => sha, 'createdAt' => '2026-01-02T03:04:05Z' }]

    it 'fails, saying why there may be none, when main has no runs either' do
      output, status = rake_ci([])
      expect(status).to eq(1)
      expect(output).to include('No runs for this commit', 'No runs for main either.')
      expect(gh_calls.drop(1)).to eq([branch_query('main')])
    end

    it "shows the runs of main's newest run's commit, noting it's not in this clone, " \
       "and fails though they passed, as they aren't HEAD's" do
      output, status = rake_ci([], main_runs: newest_run, other_runs: passed)
      expect(status).to eq(1)
      expect(output).to include('No runs for this commit',
        "The newest run on main, started 2026-01-02T03:04:05Z, is for this commit:\n" \
        "CI for #{other_short} (not in this clone)\n",
        "HEAD's commit has no runs; these are for #{other_short}")
        .and match(%r{^  CI \(push\)\s+success\s+\S+/runs/1$})
      expect(gh_calls.drop(1)).to eq([branch_query('main'), commit_query])
    end

    it "shows those runs' failed jobs' logs" do
      output, status = rake_ci([], main_runs: newest_run, other_runs: [run(1, 'CI', 'failure')])
      expect(status).to eq(1)
      expect(output).to include("CI (push) failed jobs' logs:", 'log of run 1', 'Failed: CI (push)')
    end

    it "uses another branch's own newest run, not main's" do
      output, = rake_ci([], branch: 'feature', branch_runs: newest_run, other_runs: passed)
      expect(output).to include('The newest run on feature,')
      expect(gh_calls.drop(1)).to eq([branch_query('feature'), commit_query])
    end

    it "falls back to main's newest run when another branch has none, as for one pushed only to backup" do
      output, = rake_ci([], branch: 'backup', main_runs: newest_run, other_runs: passed)
      expect(output).to include('The newest run on main,')
      expect(gh_calls.drop(1)).to eq([branch_query('backup'), branch_query('main'), commit_query])
    end

    it 'names both branches when neither has runs' do
      output, status = rake_ci([], branch: 'backup')
      expect(status).to eq(1)
      expect(output).to include('No runs for backup or main either.')
    end

    [['a detached HEAD', 'HEAD'], ["a current branch git can't name", '']].each do |what, branch|
      it "uses main's newest run for #{what}" do
        output, = rake_ci([], branch:, main_runs: newest_run, other_runs: passed)
        expect(output).to include('The newest run on main,')
        expect(gh_calls.drop(1)).to eq([branch_query('main'), commit_query])
      end
    end

    it 'skips a newest run with no commit, rather than asking gh for the runs of ""' do
      output, status = rake_ci([], main_runs: newest_run(''))
      expect(status).to eq(1)
      expect(output).to include('No runs for main either.')
      expect(gh_calls.drop(1)).to eq([branch_query('main')])
    end

    it "fails, rather than show an empty table, when gh lists no runs for the newest run's commit" do
      output, status = rake_ci([], main_runs: newest_run)
      expect(status).to eq(1)
      expect(output).to include("gh lists no runs for #{other_short}, though.")
    end
  end

  it 'reports a completed run with no conclusion (which gh gives as "") as unknown, and not a pass' do
    output, status = rake_ci([run(1, 'CI', '')])
    expect(status).to eq(1)
    expect(output).to match(/^  CI \(push\)\s+unknown/).and include('Failed: CI (push)')
  end
end
