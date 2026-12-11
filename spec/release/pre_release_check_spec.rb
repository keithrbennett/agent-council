# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'pathname'
require 'rbconfig'
require 'tmpdir'
require_relative '../../scripts/release/pre_release_check'

RSpec.describe AgentCouncil::Release::PreReleaseCheck do
  let(:tmp_root) { Pathname.new(Dir.mktmpdir('agent-council-pre-release')) }
  let(:head_sha) { 'a' * 40 }
  let(:remote_sha) { 'b' * 40 }
  let(:other_sha) { 'c' * 40 }
  let(:checker) { described_class.new }

  before do
    FileUtils.mkdir_p(tmp_root.join('lib/agent_council'))
    tmp_root.join('lib/agent_council/version.rb').write("module AgentCouncil\n  VERSION = '0.4.0'\nend\n")
    tmp_root.join('RELEASE_NOTES.md').write("# Release Notes\n\n## 0.4.0 (2026-12-01)\n\n- Released.\n")
    stub_const('AgentCouncil::Release::PreReleaseCheck::ROOT', tmp_root)
  end

  after { FileUtils.remove_entry(tmp_root) }

  it 'can be loaded from bin/pre-release-check without running the check' do
    allow(described_class).to receive(:new)
    load File.expand_path('../../bin/pre-release-check', __dir__)
    expect(described_class).not_to have_received(:new)
  end

  def ci_run(id, status: 'completed', conclusion: 'success', event: 'push',
    created_at: '2026-12-01T00:00:00Z')
    { 'databaseId' => id, 'headSha' => head_sha, 'status' => status,
      'conclusion' => conclusion, 'event' => event, 'createdAt' => created_at }
  end

  def stub_passing_commands(checker_instance, ci_runs_json:, security_runs_json: ci_runs_json)
    allow(checker_instance).to receive(:run_command) do |cmd, **_kwargs|
      case cmd
      when %w[git status --porcelain], %w[git fetch origin --tags], ['git', 'tag', '-l', 'v0.4.0']
        ''
      when %w[git rev-parse --abbrev-ref HEAD] then 'main'
      when %w[git rev-parse HEAD], %w[git rev-parse origin/main] then head_sha
      when %w[gem build agent-council.gemspec --output pkg/release/agent-council-0.4.0.gem]
        tmp_root.join('pkg/release/agent-council-0.4.0.gem').write('fake-gem-bytes')
        ''
      else
        if cmd[0..2] == %w[gh run list] && cmd.include?('ci.yml')
          ci_runs_json
        elsif cmd[0..2] == %w[gh run list] && cmd.include?('security.yml')
          security_runs_json
        else
          raise "Unexpected command: #{cmd.inspect}"
        end
      end
    end
  end

  it 'passes when tree is clean, on synced main, CI and Security passed, and gem builds' do
    runs = JSON.generate([ci_run(42)])
    stub_passing_commands(checker, ci_runs_json: runs)

    expect { checker.call }.to output(
      include(
        '✓ Git working tree is clean',
        '✓ Preparing release for version 0.4.0',
        '✓ Release notes found for 0.4.0',
        '✓ Tag v0.4.0 does not yet exist',
        '✓ GitHub Actions CI passed',
        '✓ Gem built successfully',
        'Build complete! pkg/release/agent-council-0.4.0.gem is the authoritative artifact; ' \
        'do not rebuild it.',
        "Built from commit: #{head_sha}",
        'bundle exec rake release:smoke_test',
        "git tag -a v0.4.0 -m 'Version 0.4.0' #{head_sha}",
        'sha256sum pkg/release/agent-council-0.4.0.gem   ' \
        '# macOS: shasum -a 256 pkg/release/agent-council-0.4.0.gem',
        'gem push pkg/release/agent-council-0.4.0.gem'
      )
    ).to_stdout
  end

  it 'warns when RELEASE_NOTES.md still has unreleased content' do
    tmp_root.join('RELEASE_NOTES.md').write(
      "# Release Notes\n\n## Unreleased\n\n- Stray item\n\n## 0.4.0 (2026-12-01)\n\n- Released.\n"
    )
    stub_passing_commands(checker, ci_runs_json: JSON.generate([ci_run(42)]))

    expect { checker.call }
      .to output(/✓ Gem built successfully/).to_stdout
      .and output(/WARNING: RELEASE_NOTES\.md still has unreleased content/).to_stderr
  end

  it 'aborts when the working tree has uncommitted changes' do
    allow(checker).to receive(:run_command).with(%w[git status --porcelain], print_output: false)
      .and_return(' M README.md')

    expect { checker.call }
      .to output(/Uncommitted changes present/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts when RELEASE_NOTES.md still marks the version as unreleased' do
    tmp_root.join('RELEASE_NOTES.md').write("# Release Notes\n\n## 0.4.0 (unreleased)\n\n- WIP.\n")
    allow(checker).to receive(:run_command).with(%w[git status --porcelain], print_output: false)
      .and_return('')

    expect { checker.call }
      .to output.to_stdout
      .and output(
        /No finalized '## 0\.4\.0 \(YYYY-MM-DD\)' section.*release:bump\[0\.4\.0\]/m
      ).to_stderr
      .and raise_error(SystemExit)
  end

  it 'suggests bumping to the base version when version.rb is still a prerelease' do
    tmp_root.join('lib/agent_council/version.rb').write("module AgentCouncil\n  VERSION = '0.4.0.pre'\nend\n")
    tmp_root.join('RELEASE_NOTES.md').write("# Release Notes\n\n## 0.4.0 (unreleased)\n\n- WIP.\n")
    allow(checker).to receive(:run_command).with(%w[git status --porcelain], print_output: false)
      .and_return('')

    expect { checker.call }
      .to output.to_stdout
      .and output(/release:bump\[0\.4\.0\]/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts when not on main' do
    allow(checker).to receive(:run_command).with(%w[git status --porcelain], print_output: false)
      .and_return('')
    allow(checker).to receive(:run_command).with(%w[git rev-parse --abbrev-ref HEAD], print_output: false)
      .and_return('feature/release')

    expect { checker.call }
      .to output.to_stdout
      .and output(/Releases must be cut from the main branch/).to_stderr
      .and raise_error(SystemExit)
  end

  context 'when local main is not in sync with origin/main' do
    def stub_sync(base_sha)
      allow(checker).to receive(:run_command) do |cmd, **_kwargs|
        case cmd
        when %w[git status --porcelain], %w[git fetch origin --tags] then ''
        when %w[git rev-parse --abbrev-ref HEAD] then 'main'
        when %w[git rev-parse HEAD] then head_sha
        when %w[git rev-parse origin/main] then remote_sha
        when %w[git merge-base HEAD origin/main] then base_sha
        else raise "Unexpected command: #{cmd.inspect}"
        end
      end
    end

    it 'aborts when local main is behind origin' do
      stub_sync(head_sha)
      expect { checker.call }
        .to output.to_stdout
        .and output(/Local main is behind origin/).to_stderr
        .and raise_error(SystemExit)
    end

    it 'aborts when local main is ahead of origin' do
      stub_sync(remote_sha)
      expect { checker.call }
        .to output.to_stdout
        .and output(/Local main is ahead of origin/).to_stderr
        .and raise_error(SystemExit)
    end

    it 'aborts when local main has diverged from origin' do
      stub_sync(other_sha)
      expect { checker.call }
        .to output.to_stdout
        .and output(/Local main has diverged from origin/).to_stderr
        .and raise_error(SystemExit)
    end
  end

  it 'aborts on an existing release tag before checking CI' do
    allow(checker).to receive(:run_command) do |cmd, **_kwargs|
      case cmd
      when %w[git status --porcelain], %w[git fetch origin --tags] then ''
      when %w[git rev-parse --abbrev-ref HEAD] then 'main'
      when %w[git rev-parse HEAD], %w[git rev-parse origin/main] then head_sha
      when ['git', 'tag', '-l', 'v0.4.0'] then 'v0.4.0'
      else raise "Should not have run: #{cmd.inspect}"
      end
    end

    expect { checker.call }
      .to output.to_stdout
      .and output(/Tag v0\.4\.0 already exists/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'watches an in-progress newest run via run_interactive even if an older run succeeded' do
    runs = JSON.generate([
      ci_run(10, status: 'completed', conclusion: 'success', created_at: '2026-12-01T00:00:00Z'),
      ci_run(11, status: 'in_progress', conclusion: nil, created_at: '2026-12-01T01:00:00Z'),
    ])
    stub_passing_commands(checker, ci_runs_json: runs)
    watched = []
    allow(checker).to receive(:run_interactive) { |cmd| watched << cmd }

    expect { checker.call }.to output(/✓ Gem built successfully/).to_stdout
    expect(watched).to eq([
      %w[gh run watch 11 --exit-status],
      %w[gh run watch 11 --exit-status],
    ])
  end

  it 'dispatches a fresh run when the newest run failed even if an older run succeeded' do
    old_runs = JSON.generate([
      ci_run(10, status: 'completed', conclusion: 'success', created_at: '2026-12-01T00:00:00Z'),
      ci_run(12, status: 'completed', conclusion: 'failure', created_at: '2026-12-01T01:00:00Z'),
    ])
    new_runs = JSON.generate([
      ci_run(10, status: 'completed', conclusion: 'success', created_at: '2026-12-01T00:00:00Z'),
      ci_run(12, status: 'completed', conclusion: 'failure', created_at: '2026-12-01T01:00:00Z'),
      ci_run(20, status: 'in_progress', conclusion: nil, event: 'workflow_dispatch',
        created_at: '2026-12-01T02:00:00Z'),
    ])
    dispatched = []
    watched = []

    allow(checker).to receive(:run_interactive) { |cmd| watched << cmd }
    allow(checker).to receive(:run_command) do |cmd, **_kwargs|
      case cmd
      when %w[git status --porcelain], %w[git fetch origin --tags], ['git', 'tag', '-l', 'v0.4.0'] then ''
      when %w[git rev-parse --abbrev-ref HEAD] then 'main'
      when %w[git rev-parse HEAD], %w[git rev-parse origin/main] then head_sha
      when %w[gem build agent-council.gemspec --output pkg/release/agent-council-0.4.0.gem]
        tmp_root.join('pkg/release/agent-council-0.4.0.gem').write('fake-gem-bytes')
        ''
      else
        case cmd[0..2]
        when %w[gh workflow run]
          dispatched << cmd[3]
          ''
        when %w[gh run list]
          workflow = cmd[cmd.index('--workflow') + 1]
          dispatched.include?(workflow) ? new_runs : old_runs
        else
          raise "Unexpected command: #{cmd.inspect}"
        end
      end
    end

    expect { checker.call }.to output(/Latest ci\.yml run 12 finished with "failure"/).to_stdout
    expect(dispatched).to eq(%w[ci.yml security.yml])
    expect(watched).to eq([%w[gh run watch 20 --exit-status], %w[gh run watch 20 --exit-status]])
  end

  it 'dispatches and watches when no CI runs exist yet, and aborts on timeout' do
    stub_const('AgentCouncil::Release::PreReleaseCheck::CI_POLL_ATTEMPTS', 2)
    stub_const('AgentCouncil::Release::PreReleaseCheck::CI_POLL_INTERVAL', 0)

    allow(checker).to receive(:run_command) do |cmd, **_kwargs|
      case cmd
      when %w[git status --porcelain], %w[git fetch origin --tags], ['git', 'tag', '-l', 'v0.4.0'] then ''
      when %w[git rev-parse --abbrev-ref HEAD] then 'main'
      when %w[git rev-parse HEAD], %w[git rev-parse origin/main] then head_sha
      else
        case cmd[0..2]
        when %w[gh workflow run] then ''
        when %w[gh run list] then '[]'
        else raise "Unexpected command: #{cmd.inspect}"
        end
      end
    end

    expect { checker.call }
      .to output(/Waiting for ci\.yml workflow to initialize/).to_stdout
      .and output(/Timed out waiting for ci\.yml workflow run/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts with a clear message when gh returns invalid JSON' do
    stub_passing_commands(checker, ci_runs_json: 'not-json')

    expect { checker.call }
      .to output.to_stdout
      .and output(/Failed to parse GitHub API response/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'dispatches and watches fresh workflow runs when rerun_ci is true' do
    rerun_checker = described_class.new(rerun_ci: true)
    old_runs = JSON.generate([ci_run(10)])
    new_runs = JSON.generate([
      ci_run(10),
      ci_run(99, status: 'in_progress', conclusion: nil, event: 'workflow_dispatch',
        created_at: '2026-12-01T01:00:00Z'),
    ])
    dispatched = []
    watched = []

    allow(rerun_checker).to receive(:run_interactive) { |cmd| watched << cmd[3] }
    allow(rerun_checker).to receive(:run_command) do |cmd, **_kwargs|
      case cmd
      when %w[git status --porcelain], %w[git fetch origin --tags], ['git', 'tag', '-l', 'v0.4.0'] then ''
      when %w[git rev-parse --abbrev-ref HEAD] then 'main'
      when %w[git rev-parse HEAD], %w[git rev-parse origin/main] then head_sha
      when %w[gem build agent-council.gemspec --output pkg/release/agent-council-0.4.0.gem]
        tmp_root.join('pkg/release/agent-council-0.4.0.gem').write('fake-gem-bytes')
        ''
      else
        case cmd[0..2]
        when %w[gh workflow run]
          dispatched << cmd[3]
          ''
        when %w[gh run list]
          workflow = cmd[cmd.index('--workflow') + 1]
          dispatched.include?(workflow) ? new_runs : old_runs
        else
          raise "Unexpected command: #{cmd.inspect}"
        end
      end
    end

    expect { rerun_checker.call }.to output(/✓ Gem built successfully/).to_stdout
    expect(dispatched).to eq(%w[ci.yml security.yml])
    expect(watched).to eq(%w[99 99])
  end

  it 'aborts when RELEASE_NOTES.md has an empty section for the version' do
    tmp_root.join('RELEASE_NOTES.md').write(
      "# Release Notes\n\n## 0.4.0 (2026-12-01)\n\n## 0.3.0 (2026-11-20)\n"
    )
    allow(checker).to receive(:run_command).with(%w[git status --porcelain], print_output: false)
      .and_return('')

    expect { checker.call }
      .to output.to_stdout
      .and output(/RELEASE_NOTES\.md section for 0\.4\.0 is empty/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts when VERSION is missing or invalid in version.rb' do
    allow(checker).to receive(:run_command).with(%w[git status --porcelain], print_output: false)
      .and_return('')

    tmp_root.join('lib/agent_council/version.rb').write("module AgentCouncil\nend\n")
    expect { checker.call }
      .to output.to_stdout
      .and output(/Could not find exactly one VERSION constant/).to_stderr
      .and raise_error(SystemExit)

    tmp_root.join('lib/agent_council/version.rb').write(
      "module AgentCouncil\n  VERSION = '0.4.0-rc.1'\nend\n"
    )
    expect { checker.call }
      .to output.to_stdout
      .and output(/Invalid release version/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts before building if HEAD moved while waiting on CI' do
    rev_parse_calls = 0
    runs = JSON.generate([ci_run(42)])
    allow(checker).to receive(:run_command) do |cmd, **_kwargs|
      case cmd
      when %w[git status --porcelain], %w[git fetch origin --tags], ['git', 'tag', '-l', 'v0.4.0'] then ''
      when %w[git rev-parse --abbrev-ref HEAD] then 'main'
      when %w[git rev-parse origin/main] then head_sha
      when %w[git rev-parse HEAD]
        rev_parse_calls += 1
        rev_parse_calls == 1 ? head_sha : other_sha
      when ->(c) { c[0..1] == %w[gem build] }
        raise 'Should not build after HEAD moved'
      else
        cmd[0..2] == %w[gh run list] ? runs : raise("Unexpected command: #{cmd.inspect}")
      end
    end

    expect { checker.call }
      .to output.to_stdout
      .and output(/HEAD moved from #{head_sha} to #{other_sha} while waiting for CI/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts before building if origin/main moved while waiting on CI' do
    remote_calls = 0
    runs = JSON.generate([ci_run(42)])
    allow(checker).to receive(:run_command) do |cmd, **_kwargs|
      case cmd
      when %w[git status --porcelain], %w[git fetch origin --tags], ['git', 'tag', '-l', 'v0.4.0'] then ''
      when %w[git rev-parse --abbrev-ref HEAD] then 'main'
      when %w[git rev-parse HEAD] then head_sha
      when %w[git rev-parse origin/main]
        remote_calls += 1
        remote_calls == 1 ? head_sha : remote_sha
      when ->(c) { c[0..1] == %w[gem build] }
        raise 'Should not build after origin/main moved'
      else
        cmd[0..2] == %w[gh run list] ? runs : raise("Unexpected command: #{cmd.inspect}")
      end
    end

    expect { checker.call }
      .to output.to_stdout
      .and output(/origin\/main moved from #{head_sha} to #{remote_sha} while waiting for CI/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'reads UTF-8 RELEASE_NOTES.md without crashing under LC_ALL=C' do
    project_root = File.expand_path('../..', __dir__)
    script = <<~RUBY
      require File.expand_path('scripts/release/pre_release_check')
      checker = AgentCouncil::Release::PreReleaseCheck.new
      checker.instance_variable_set(:@version, '0.3.0')
      checker.send(:verify_release_notes!)
      checker.send(:warn_about_unreleased_content!)
      puts 'ok'
    RUBY
    out, status = Open3.capture2e({ 'LC_ALL' => 'C', 'LANG' => 'C' },
      RbConfig.ruby, '-e', script, chdir: project_root)
    expect(status.exitstatus).to eq(0), out
    expect(out).to include('ok')
  end

  it 'validates CLI flags in bin/pre-release-check' do
    project_root = File.expand_path('../..', __dir__)
    script = File.join(project_root, 'bin/pre-release-check')

    out, status = Open3.capture2e(RbConfig.ruby, script, '--help')
    expect(status.exitstatus).to eq(0)
    expect(out).to include('Usage: bin/pre-release-check [--rerun-ci]')

    out, status = Open3.capture2e(RbConfig.ruby, script, '--bogus')
    expect(status.exitstatus).to eq(1)
    expect(out).to include('invalid option: --bogus')

    out, status = Open3.capture2e(RbConfig.ruby, script, 'extra-arg')
    expect(status.exitstatus).to eq(1)
    expect(out).to include('Usage: bin/pre-release-check [--rerun-ci]')
  end

  it 'runs bin/pre-release-check when loaded as `bundle exec ./bin/pre-release-check` loads it' do
    project_root = File.expand_path('../..', __dir__)
    # Bundler loads the script by its absolute path, leaving $PROGRAM_NAME as typed.
    loader = '$PROGRAM_NAME = "./bin/pre-release-check"; load File.expand_path("bin/pre-release-check")'
    out, status = Open3.capture2e(RbConfig.ruby, '-e', loader, '--', '--bogus', chdir: project_root)
    expect(status.exitstatus).to eq(1)
    expect(out).to include('invalid option: --bogus')
  end

  it 'rejects unrecognized arguments in rake release:check[...]' do
    project_root = File.expand_path('../..', __dir__)
    output, status = Open3.capture2e(
      RbConfig.ruby, Gem.bin_path('rake', 'rake'), 'release:check[true]',
      chdir: project_root
    )
    expect(status.exitstatus).to eq(1)
    expect(output).to include('Unknown argument to release:check: "true"')
  end
end
