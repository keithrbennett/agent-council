# frozen_string_literal: true

# End-to-end runs of exe/agent-council against a fake `pi` (and, for other
# harnesses, a fake `claude`, `codex`, `opencode`, `agy`, `omp`, `copilot`,
# `agent`, or `muse`; see write_fake_claude, write_fake_codex,
# write_fake_opencode, write_fake_agy, write_fake_omp, write_fake_copilot,
# write_fake_cursor, and write_fake_muse), mostly for Ctrl-C:
# SIGINT goes to agent-council's whole process group, as a terminal sends it.
# Agents run in process groups of their own, so they should get only the
# SIGTERM agent-council sends them; a fake pi that gets SIGINT records it.
# The fake pi's behavior is chosen by provider name:
# - done: answers at once with a report.
# - split: like done, but answers with a report whose findings and meta
#   parts are divided by the marker line, as a consolidator should.
# - utf8: answers at once with a report containing non-ASCII text.
# - escaped: the same, but \u-escaped, so pi's output itself is ASCII.
# - fails: exits 1 at once.
# - capture: like done, but first saves its prompt (stdin) to captured.txt.
# - dies: waits for SIGTERM, then writes into its TMPDIR a moment later as
#   it exits (as node does with its compile cache), so a scratch dir
#   removed before the agent has exited would be left behind.
# - deaf: survives SIGTERM, so must be killed.
# - any other name: waits, and dies by any signal that stops it.
require 'spec_helper'
require 'fileutils'
require 'json'
require 'tmpdir'

RSpec.describe 'agent-council end to end' do
  let(:project_root) { File.expand_path('..', __dir__) }
  let(:tmp_root) { Dir.mktmpdir('agent-council-e2e') }
  let(:bin_dir) { File.join(tmp_root, 'bin') }
  let(:work_dir) { File.join(tmp_root, 'work') }
  let(:child_tmp) { File.join(tmp_root, 'tmp') }
  let(:started_dir) { File.join(tmp_root, 'started') }
  let(:termed_dir) { File.join(tmp_root, 'termed') }
  let(:sigint_dir) { File.join(tmp_root, 'sigint') }
  let(:out_path) { File.join(tmp_root, 'out.txt') }
  let(:err_path) { File.join(tmp_root, 'err.txt') }
  let(:captured_path) { File.join(tmp_root, 'captured.txt') }
  let(:grace) { AgentCouncil::INTERRUPT_GRACE_SECONDS }
  let(:survivors) { [] } # filled in by run_council
  let(:exited_at) { [] } # filled in by run_council
  let(:split_answer) do # no straight single quotes: the fake pi echoes it inside them
    "## Findings\n\n1. A finding.\n\n#{AgentCouncil::CONSOLIDATED_META_MARKER}\n\n" \
      "## Agent Consultants\n\n- #1\n"
  end
  let(:split_next_answer) do
    "## Findings\n\n1. A finding.\n\n---\n\n" \
      "## Recommended further review: SINGLE-AGENT REVIEW\n\n> Check the fix.\n\n" \
      "#{AgentCouncil::CONSOLIDATED_META_MARKER}\n\n" \
      "## Agent Consultants\n\n- #1\n\n## Agent performance\n\nGood.\n\n" \
      "#{AgentCouncil::CONSOLIDATED_NEXT_PROMPT_MARKER}\n\n" \
      "Review the fix diff without editing files.\n"
  end
  let(:split_full_answer) do
    "## Findings\n\n1. A big finding.\n\n---\n\n" \
      "## Recommended further review: FULL AGENT COUNCIL REVIEW\n\n> Re-run the full council.\n\n" \
      "#{AgentCouncil::CONSOLIDATED_META_MARKER}\n\n" \
      "## Agent Consultants\n\n- #1\n\n## Agent performance\n\nGood.\n"
  end
  let(:non_ascii_answer) { 'Résumé ✓ “quoted”' }
  # The usage every fake report reports, and how its row shows it.
  let(:usage) { { input: 1000, output: 200, cacheRead: 200, cacheWrite: 0, cost: { total: 0.02 } } }
  # The fake reports' usage cells in a result table row.
  let(:usage_cell) { '1\.2k +200 +200 +\$0\.02' }

  before do
    [bin_dir, work_dir, child_tmp, started_dir, termed_dir, sigint_dir].each { |dir| FileUtils.mkdir_p(dir) }
    File.write(File.join(work_dir, 'prompt.md'), "Question?\n")
    write_fake_pi
  end

  after { FileUtils.remove_entry(tmp_root) }

  # A consolidated report's sources table row for a fake report's source.
  # A result table's row, and the Errors list below it, for a lone failed
  # run whose fake pi exited 1.
  def failed_result(label)
    name = Regexp.escape(label)
    /^  ✗   \d\d:\d\d:\d\d  #{name}(?: +-){4}\n\n  Errors:\n    #{name}: pi exited 1: boom$/
  end

  def source_row(label)
    "#{Regexp.escape("| #{label} | ")}\\d\\d:\\d\\d:\\d\\d#{Regexp.escape(' | 1.2k | 200 | 200 | $0.02 |')}"
  end

  def report_event(text)
    content = [{ type: 'text', text: text }]
    { type: 'message_end', message: { role: 'assistant', content: content, usage: usage } }
  end

  # Writes bin_dir/name, executable: a fake harness, as a bash script.
  def write_executable(name, script)
    path = File.join(bin_dir, name)
    File.write(path, "#!/usr/bin/env bash\n#{script}")
    File.chmod(0o755, path)
  end

  def write_fake_pi
    dying_writes = 'sleep 0.1; mkdir -p "$TMPDIR/c/d"; echo >"$TMPDIR/c/d/f"'
    write_executable('pi', <<~SH)
      case " $* " in
        *" --provider capture "*) cat >"#{captured_path}"; echo '#{JSON.generate(report_event('Answer.'))}'; exit 0 ;;
      esac
      cat >/dev/null
      trap 'touch "#{sigint_dir}/$$"' INT
      case " $* " in
        *" --provider done "*) echo '#{JSON.generate(report_event('Answer.'))}'; exit 0 ;;
        *" --provider split "*) echo '#{JSON.generate(report_event(split_answer))}'; exit 0 ;;
        *" --provider split_next "*) echo '#{JSON.generate(report_event(split_next_answer))}'; exit 0 ;;
        *" --provider split_full "*) echo '#{JSON.generate(report_event(split_full_answer))}'; exit 0 ;;
        *" --provider utf8 "*) echo '#{JSON.generate(report_event(non_ascii_answer))}'; exit 0 ;;
        *" --provider escaped "*) echo '#{JSON.generate(report_event(non_ascii_answer), ascii_only: true)}'; exit 0 ;;
        *" --provider fails "*) echo 'boom' >&2; exit 1 ;;
        *" --provider dies "*) trap 'touch "#{termed_dir}/$$"; #{dying_writes}; exit 143' TERM ;;
        *" --provider deaf "*) trap 'touch "#{termed_dir}/$$"' TERM ;;
      esac
      touch "#{started_dir}/$$"
      # A foreground loop: a background job would ignore SIGINT and hold
      # agent-council's pipes open.
      while :; do sleep 0.1; done
    SH
  end

  def write_config(providers, consolidator: nil)
    agents = providers.map.with_index(1) do |provider, i|
      { 'harness' => 'pi', 'provider' => provider, 'model' => "m#{i}" }
    end
    config = { 'agents' => agents }
    config['consolidator'] = { 'harness' => 'pi', 'provider' => consolidator, 'model' => 'c' } if consolidator
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))
  end

  def monotonic_now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Each run starts a JVM for agent-council on JRuby, which under load (e.g.
  # several suites at once or a busy CI runner) can take several times as long.
  def timeout_scale = RUBY_ENGINE == 'jruby' ? 6 : 1

  # How long run_council lets agent-council take, before scaling.
  def exit_timeout = 15

  # scale: 1 for waits agent-council's speed doesn't affect.
  def wait_until(timeout, what, scale: timeout_scale, detail: nil)
    deadline = monotonic_now + (timeout * scale)
    until yield
      if monotonic_now > deadline
        extra = detail&.call
        raise ["timed out waiting for #{what}", extra].compact.join("\n")
      end

      sleep 0.05
    end
  end

  # Ruby options that make an agent-council process measure its coverage
  # too (see end_to_end_coverage.rb), when this one measures its own. Not
  # under JRuby, whose coverage this suite doesn't report.
  def coverage_options
    return [] unless RUBY_ENGINE == 'ruby' && defined?(SimpleCovSetup) && SimpleCovSetup.started?

    ['-r', File.join(project_root, 'spec', 'end_to_end_coverage.rb')]
  end

  # Runs agent-council in its own process group and returns its exit status.
  # With a block, waits until `started` fake agents are waiting, then yields
  # the group's pid for signalling. Afterwards, records in `survivors` the
  # fake agents still running once agent-council has exited, then kills
  # everything, so a regression fails the spec instead of hanging it. env:
  # extra child environment (a nil value unsets the variable). args:
  # agent-council's arguments. out: where its stdout goes.
  def run_council(started: 0, ignoring_hup: false, env: {}, args: %w[prompt.md config.yml], out: out_path)
    env = { 'PATH' => "#{bin_dir}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}", 'TMPDIR' => child_tmp, **env }
    exe = File.join(project_root, 'exe', 'agent-council')
    cmd = [RbConfig.ruby, *coverage_options, '-I', File.join(project_root, 'lib'), exe, *args]
    cmd = ['sh', '-c', 'trap "" HUP; exec "$@"', 'sh', *cmd] if ignoring_hup # as nohup does
    pid = Process.spawn(env, *cmd, chdir: work_dir, pgroup: true, out: out, err: err_path)
    status = nil
    begin
      if block_given?
        wait_until(10, 'agents to start', detail: -> {
          "started #{Dir.children(started_dir).size}/#{started}\n#{output_report}"
        }) do
          if (status = Process.wait2(pid, Process::WNOHANG)&.last)
            raise "agent-council exited early (#{status}) waiting for agents to start " \
                  "(started #{Dir.children(started_dir).size}/#{started})\n#{output_report}"
          end

          Dir.children(started_dir).size == started
        end
        yield pid
      end
      wait_until(exit_timeout, 'agent-council to exit', detail: -> { output_report }) do
        status = Process.wait2(pid, Process::WNOHANG)&.last
      end
      exited_at << monotonic_now
      survivors.replace(agents_alive_after(2))
    ensure
      # Each fake agent leads its own process group.
      [pid, *agent_pids].each { |group| kill_group(group) }
      begin
        Process.wait(pid) if status.nil?
      rescue Errno::ECHILD
        nil # already reaped by a failing expectation in the block
      end
    end
    status
  end

  def agent_pids = Dir.children(started_dir).map(&:to_i)

  def alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  # The fake agents still alive after up to `timeout` seconds (killed agents
  # are reaped by init once agent-council has exited).
  def agents_alive_after(timeout)
    wait_until(timeout, 'agents to exit', scale: 1) { agent_pids.none? { |pid| alive?(pid) } }
    []
  rescue RuntimeError
    agent_pids.select { |pid| alive?(pid) }
  end

  def kill_group(pgid)
    Process.kill('KILL', -pgid)
  rescue Errno::ESRCH
    nil
  end

  # The child's output is UTF-8 whatever the locale (see the LANG=C spec).
  def out = File.read(out_path, encoding: 'UTF-8')
  def err = File.read(err_path, encoding: 'UTF-8')
  def output_report = "stdout:\n#{out}\nstderr:\n#{err}"
  def reports(pattern) = Dir.glob(File.join(work_dir, 'agent-council-reports', '*', '*', pattern))

  # "Interrupted." with no stack trace; tolerates unrelated warnings (e.g.
  # from RUBYOPT=-w) in the child's stderr.
  def expect_quiet_interrupt
    expect(err).to include('Interrupted.'), output_report
    expect(err).not_to match(/:\d+:in /), output_report # a backtrace line
  end

  # Each agent got SIGTERM from agent-council, none got the terminal's
  # SIGINT, and none outlived agent-council.
  def expect_agents_terminated(count)
    expect(Dir.children(termed_dir).size).to eq(count)
    expect(Dir.children(sigint_dir)).to be_empty
    expect(survivors).to be_empty
  end

  # agent-council died by the signal, as a shell expects (so, e.g., a loop
  # running it stops on Ctrl-C), except QUIT, which exits 131 instead of
  # dumping core (MRI only; JRuby leaves QUIT to the JVM).
  def expect_died_by(status, signal)
    if signal == 'QUIT'
      expect(status.exitstatus).to eq(131), output_report
    else
      expect(status.termsig).to eq(Signal.list.fetch(signal)), output_report
    end
  end

  def leftover_scratch_dirs = Dir.children(child_tmp).grep(/\Aagent-council-/)

  # Its pid line is flushed, so it shows while the run goes on, even with
  # stdout a file, and so are its finish lines, which wait for every agent
  # to start.
  it 'lets one agent be stopped by its printed pid, the others going on' do
    write_config(%w[hangs hangs])
    pid_of = ->(n) { File.read(out_path)[/^  - pid (\d+)  ##{n} pi \/ hangs \/ m#{n}$/, 1] }

    status = run_council(started: 2) do
      wait_until(5, 'the pid lines') { pid_of.(1) && pid_of.(2) }
      Process.kill('TERM', -Integer(pid_of.(2)))
      wait_until(5, "#2's finish line") { File.read(out_path).include?('✗') }
      expect(File.read(out_path)).not_to match(/✗ \S+  #1/) # #1 still running
      Process.kill('TERM', -Integer(pid_of.(1)))
    end

    expect(status.exitstatus).to eq(1), output_report
    expect(out).to match(/^Started Agents:\n(  - pid \d+  #[12] .*\n){2}\nFinished Agents:\n  ✗ /),
      output_report
    expect(out).to match(%r{^  ✗ \d\d:\d\d:\d\d  #2 pi / hangs / m2\n      pi was stopped by SIGTERM$}),
      output_report
    expect(out.index(/✗ \S+  #2/)).to be < out.index(/✗ \S+  #1/), output_report
    analysts = JSON.parse(File.read(reports('run.json').first))['analysts']
    expect(analysts.map { |entry| entry['error'] }).to eq(['pi was stopped by SIGTERM'] * 2)
  end

  it 'consolidates the other reports when one agent is stopped by its pid' do
    write_config(%w[done hangs], consolidator: 'done')

    status = run_council(started: 1) do
      wait_until(5, 'the pid line') { File.read(out_path)[/^  - pid (\d+)  #2 pi \/ hangs/] }
      Process.kill('TERM', -Integer(File.read(out_path)[/^  - pid (\d+)  #2 pi \/ hangs/, 1]))
    end

    expect(status.exitstatus).to eq(1), output_report
    expect(out).to include('--- Reviews complete (1/2 succeeded', '--- Consolidation complete ---'),
      output_report
  end

  # Once its stdout's reader has gone, as with `| head`, agent-council
  # can't print, but goes on: dying would lose run.json and leave its
  # agents running. Every write after the pipe closes fails (the finish
  # lines, the Reviews table, the summary), and run.json comes after them.
  it 'goes on when its output pipe closes while agents run' do
    write_config(%w[hangs hangs])
    reader, writer = IO.pipe
    seen = +''
    pid_of = ->(n) { seen[/^  - pid (\d+)  ##{n} pi \/ hangs/, 1] }

    status = run_council(started: 2, out: writer) do
      writer.close
      wait_until(5, 'the pid lines') do
        chunk = reader.read_nonblock(4096, exception: false)
        seen << chunk if chunk.is_a?(String)
        pid_of.(1) && pid_of.(2)
      end
      reader.close
      [2, 1].each { |n| Process.kill('TERM', -Integer(pid_of.(n))) }
    end

    expect(status.exitstatus).to eq(1), err
    analysts = JSON.parse(File.read(reports('run.json').first))['analysts']
    expect(analysts.map { |entry| entry['error'] }).to eq(['pi was stopped by SIGTERM'] * 2)
    expect(err).not_to match(/EPIPE|Broken pipe/i)
    expect(survivors).to be_empty
  end

  # As with `| true`: every write fails, from the first (MRI fails on the
  # flush it makes before spawning the first agent, JRuby on the first
  # write).
  it 'runs and consolidates with its output pipe closed from the start' do
    write_config(%w[done done], consolidator: 'done')
    reader, writer = IO.pipe
    reader.close

    status = run_council(out: writer)
    writer.close

    expect(status.exitstatus).to eq(0), err
    run = JSON.parse(File.read(reports('run.json').first))
    expect([*run['analysts'], *run['consolidations']].map { |entry| entry['ok'] }).to eq([true] * 3), err
    expect(reports('*consolidated*.md').size).to eq(1)
    expect(err).not_to match(/EPIPE|Broken pipe/i)

    File.delete(reports('*consolidated*.md').first)
    reader, writer = IO.pipe
    reader.close
    run_dir = Dir.glob('agent-council-reports/*/*', base: work_dir).first
    expect(run_council(out: writer, args: ['--consolidate', run_dir]).exitstatus).to eq(0), err
    writer.close
    expect(reports('*consolidated*.md').size).to eq(1)
    expect(err).not_to match(/EPIPE|Broken pipe/i)
  end

  it 'reports progress and consolidates on an uninterrupted run' do
    write_config(%w[done done], consolidator: 'done')

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    expect(out.scan(/^  - pid \d+  #[12] pi \/ done \/ m[12]$/).size).to eq(2), output_report # spawned
    expect(out.scan(/^  ✓ \d\d:\d\d:\d\d  #[12] pi \/ done/).size).to eq(2), output_report # progress
    expect(out).to match(%r{^Consolidation Report \(in [^)]+\):\n  - pid \d+  pi / done / c\n}),
      output_report
    reviews_rows = out.scan(/^  ✓   \d\d:\d\d:\d\d  #[12] pi \/ done \/ m[12]  #{usage_cell}$/)
    expect(reviews_rows.size).to eq(2), output_report
    expect(out).to include('--- Reviews complete (2/2 succeeded; 2.4k in (400 cached) / 400 out, $0.04) ---',
      '--- Consolidation complete ---')
    expect(out.index('Reviews (in ')).to be < out.index('Consolidation Report (in ')
    expect(out).to include(
      "Working Dir: #{File.realpath(work_dir)}\nConfig:      config.yml\nPrompt:      prompt.md\n"
    ), output_report
    expect(out).to match(%r{^Prompt:      prompt\.md\nRun Dir:     agent-council-reports/\S+$}), output_report
    expect(out).to include("Configured Review Agents (2):\n  #1 pi / done / m1\n  #2 pi / done / m2\n")
    expect(out).to include("Configured Consolidator Agent:\n  pi / done / c\n\n" \
      "Run this in another terminal to see (sub)process statuses:\nagent-council-ps #{status.pid}\n\n" \
      "Started Agents:\n")
    expect(reports('reviews/*.md').size).to eq(2)
    expect(reports('*consolidated*.md').size).to eq(1)
    expect(leftover_scratch_dirs).to be_empty
  end

  it 'shows a default config as [default] and its absolute path, with nothing on stderr' do
    write_config(%w[done])
    FileUtils.mv(File.join(work_dir, 'config.yml'), File.join(work_dir, 'agent-council.yml'))

    expect(run_council(args: %w[prompt.md]).exitstatus).to eq(0), output_report
    default_config = File.join(File.realpath(work_dir), 'agent-council.yml')
    expect(out).to include("Config:      [default] #{default_config}\n")
    expect(err).to be_empty
  end

  it 'reports a failed consolidation without affecting the exit status' do
    write_config(%w[done], consolidator: 'fails')

    expect(run_council.exitstatus).to eq(0), output_report
    expect(out).to match(failed_result('pi / fails / c')), output_report
    expect(out).to end_with("\n--- Consolidation error ---\n")
    expect(reports('*consolidated*.md')).to be_empty
  end

  it 'names the input copies in analyst front matter, and shows duration and usage in the byline' do
    write_config(%w[done])

    expect(run_council.exitstatus).to eq(0), output_report
    text = File.read(reports('reviews/*.md').first, encoding: 'UTF-8')
    fields, = AgentCouncil.parse_front_matter(text)
    expect(fields).to include('prompt_file' => 'prompt.md', 'config_file' => 'config.yml')
    expect(fields['project_root']).to eq(AgentCouncil.display_source_path(File.realpath(work_dir)))
    expect(fields['config_source']).to end_with('config.yml')
    expect(fields['run_stamp']).to match(/\A\d{4}-\d\d-\d\d-\d\d-\d\d-\d\d\z/)
    expect(fields.keys).not_to include('duration', 'usage') # in run.json
    expect(text).to include("| project_root | #{fields['project_root']} |")
    expect(text).to match(/^\| duration \| \d\d:\d\d:\d\d \|$/)
    expect(text).to include('| usage | 1.2k in (200 cached) / 200 out, $0.02 |')
  end

  it 'writes every agent, failed ones included, and the total usage to run.json' do
    write_config(%w[done fails], consolidator: 'done')

    expect(run_council.exitstatus).to eq(1), output_report
    data = JSON.parse(File.read(reports('run.json').first))
    runs = data['analysts'] + data['consolidations']
    expect(runs.map { |run| run.delete('duration_seconds') }).to all(be_a(Numeric))
    report = File.basename(reports('reviews/*.md').first)
    stored = { 'input' => 1000, 'output' => 200, 'cache_read' => 200, 'cache_write' => 0, 'cost' => 0.02 }
    expect(data).to eq(
      'analysts'         => [
        { 'agent_index' => 1, 'harness' => 'pi', 'provider' => 'done', 'model' => 'm1', 'ok' => true,
          'report' => "reviews/#{report}", 'usage' => stored },
        { 'agent_index' => 2, 'harness' => 'pi', 'provider' => 'fails', 'model' => 'm2', 'ok' => false,
          'error' => 'pi exited 1: boom', 'usage' => nil },
      ],
      'consolidations'   => [
        { 'harness' => 'pi', 'provider' => 'done', 'model' => 'c', 'ok' => true,
          'report' => File.basename(reports('*consolidated*.md').first), 'usage' => stored },
      ],
      'total_usage'      => stored.merge('input' => 2000, 'output' => 400, 'cache_read' => 400,
        'cost' => 0.04),
      'total_usage_runs' => 2,
      'known_cost'       => 0.04,
      'known_cost_runs'  => 2
    )
  end

  it 'lists only the reports consolidated, not failed agents, as sources' do
    write_config(%w[done fails], consolidator: 'done')

    expect(run_council.exitstatus).to eq(1), output_report
    expect(out).to include(
      '--- Reviews complete (1/2 succeeded; 1.2k in (200 cached) / 200 out, $0.02 ' \
      '(from 1 of 2 agents)) ---',
      '--- Consolidation complete ---'
    )
    # The finish line, with its error on a line of its own.
    expect(out).to match(/^  ✗ \d\d:\d\d:\d\d  #2 pi \/ fails \/ m2\n      pi exited 1: boom$/),
      output_report
    expect(out).to match(failed_result('#2 pi / fails / m2')), output_report
    consolidated = File.read(reports('*consolidated*.md').first, encoding: 'UTF-8')
    fields, = AgentCouncil.parse_front_matter(consolidated)
    expect(fields['sources']).to eq(['#1 pi / done / m1'])
    expect(consolidated.scan(/^\| #.*$/)).to match([/\A#{source_row('#1 pi / done / m1')}\z/])
  end

  it 'splits the consolidator\'s report into findings and meta files, recorded in run.json' do
    write_config(%w[done], consolidator: 'split')

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    expect(reports('*consolidated*.md').map { |path| File.basename(path)[/_(findings|meta)\.md\z/, 1] }.sort)
      .to eq(%w[findings meta])
    findings = File.read(reports('*_findings.md').first, encoding: 'UTF-8')
    meta = File.read(reports('*_meta.md').first, encoding: 'UTF-8')
    expected_root = AgentCouncil.display_source_path(File.realpath(work_dir))
    expect(findings).to start_with("# Consolidated Findings\n\n- Run: ")
    expect(findings).to match(/^- Run: \d{4}-\d\d-\d\d-\d\d-\d\d-\d\d_prompt$/)
    expect(findings).to include("\n- Project Root: #{expected_root}\n")
    expect(findings).to match(/^- Prompt: .*prompt\.md$/)
    expect(findings).to match(/^- Consolidated by: pi \/ split \/ c, \d{4}-\d\d-\d\dT/)
    expect(findings).to include("\n- Recommended next prompt: [none]\n")
    expect(findings).to include("\nAgents consulted")
    expect(findings).to include('- #1 pi / done / m1', "## Findings\n\n1. A finding.\n")
    expect(findings).not_to match(/^---$|Consolidated Report|\| Field|=== META|Agent Consultants/)
    fields, = AgentCouncil.parse_front_matter(meta)
    expect(fields['role']).to eq('consolidator')
    expect(fields['project_root']).to eq(expected_root)
    expect(meta).to start_with("---\n")
    expect(meta).to include('# Consolidated Report', "| project_root | #{expected_root} |",
      '### Sources', '## Agent Consultants')
    expect(meta).not_to include('=== META', '## Findings')
    run = JSON.parse(File.read(Dir.glob(File.join(work_dir, 'agent-council-reports/*/*/run.json')).first))
    expect(run['consolidations'].first['report']).to end_with('_consolidated_pi_split_c_findings.md')
    expect(run['consolidations'].first['meta_report']).to end_with('_consolidated_pi_split_c_meta.md')
    expect(run['consolidations'].first).not_to include('recommended_next_prompt')
    expect(reports('recommended-next-prompt.md')).to be_empty
    meta_report = run['consolidations'].first['meta_report']
    expect(File.basename(reports('*_meta.md').first)).to eq(File.basename(meta_report))
  end

  it 'extracts an optional === NEXT PROMPT === section to recommended-next-prompt.md' do
    write_config(%w[done], consolidator: 'split_next')

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    findings = File.read(reports('*_findings.md').first, encoding: 'UTF-8')
    meta = File.read(reports('*_meta.md').first, encoding: 'UTF-8')
    next_prompts = reports('recommended-next-prompt.md')
    expect(next_prompts.size).to eq(1)
    expect(File.read(next_prompts.first, encoding: 'UTF-8'))
      .to eq("Review the fix diff without editing files.\n")
    expect(findings).to include("\n- Recommended next prompt: recommended-next-prompt.md\n")
    expect(findings).not_to include('=== NEXT PROMPT ===', 'Review the fix diff')
    expect(meta).not_to include('=== NEXT PROMPT ===', 'Review the fix diff')
    run = JSON.parse(File.read(Dir.glob(File.join(work_dir, 'agent-council-reports/*/*/run.json')).first))
    expect(run['consolidations'].first['recommended_next_prompt']).to eq('recommended-next-prompt.md')
    run_dir_pattern = '\d{4}-\d\d-\d\d/\d\d-\d\d-\d\d'
    prompt_pattern = "agent-council-reports/#{run_dir_pattern}/recommended-next-prompt\\.md"
    cmd_pattern = %r{agent-council #{prompt_pattern} "\$AGENT_COUNCIL_SINGLE_CONFIG"}
    expect(findings).to match(
      %r{\n\nProposed command:\n\n```sh\n#{cmd_pattern}\n```\n\z}
    )
    expect(File.read(out_path)).to match(
      %r{^  Recommended next prompt: #{prompt_pattern}\n  Proposed command:\n#{cmd_pattern}$}
    )
  end

  it 'proposes a follow-up command using the original prompt when no next prompt is extracted' do
    write_config(%w[done], consolidator: 'split_full')

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    findings = File.read(reports('*_findings.md').first, encoding: 'UTF-8')
    expect(findings).to include("\n- Recommended next prompt: [none]\n")
    expect(findings).to end_with("\n\nProposed command:\n\n```sh\nagent-council prompt.md config.yml\n```\n")
    expect(File.read(out_path)).to include("  Proposed command:\nagent-council prompt.md config.yml\n")
  end

  # A fake claude, answering by model: denied, with a report and a refused
  # tool call recorded in its result event; split, with a split report and
  # the same refused call, saving its prompt in bin_dir/consolidation_prompt;
  # stuck, failing at the turn limit after that call was refused.
  def write_fake_claude
    denial = { tool_name: 'Bash', tool_input: { command: 'make' } }
    stuck = JSON.generate(type: 'result', subtype: 'error_max_turns', is_error: true,
      errors: ['Reached maximum number of turns (3)'], permission_denials: [denial])
    result = ->(text, denials = []) do
      JSON.generate(type: 'result', subtype: 'success', is_error: false, result: text,
        permission_denials: denials, total_cost_usd: 0.02,
        usage: { input_tokens: 1000, output_tokens: 200, cache_read_input_tokens: 200,
                 cache_creation_input_tokens: 0 })
    end
    write_executable('claude', <<~SH)
      case " $* " in
        *" --model denied "*) cat >/dev/null; echo '#{result.call('Claude answer.', [denial])}'; exit 0 ;;
        *" --model split "*)
          cat >'#{bin_dir}/consolidation_prompt'; echo '#{result.call(split_answer, [denial])}'; exit 0 ;;
        *" --model stuck "*) cat >/dev/null; echo '#{stuck}'; exit 1 ;;
      esac
      cat >/dev/null
      exit 1
    SH
  end

  it 'runs a config mixing harnesses, each entry under its own' do
    write_fake_claude
    agents = [{ 'harness' => 'pi', 'provider' => 'done', 'model' => 'm1' },
      { 'harness' => 'claude', 'provider' => 'anthropic', 'model' => 'denied' }]
    consolidator = { 'harness' => 'claude', 'provider' => 'anthropic', 'model' => 'split' }
    config = { 'agents' => agents, 'consolidator' => consolidator }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    # Aligned on the console; reports and the consolidator get plain labels.
    expect(out).to include("Configured Review Agents (2):\n  #1 pi     / done      / m1\n  " \
      "#2 claude / anthropic / denied\n")
    expect(out).to match(%r{^  - pid \d+  #1 pi     / done      / m1$})
    expect(out).to match(%r{^  ✓ \S+  #1 pi     / done      / m1$}) # finish line
    expect(out).to match(%r{^  ✓   \S+  #1 pi     / done      / m1  +\S}) # result table row
    expect(out).to include("Configured Consolidator Agent:\n  claude / anthropic / split")
    warning = 'Warning: Claude Code refused 1 tool call: Bash (make)'
    expect(out).to match(%r{^  ✓ \S+  #2 claude / anthropic / denied\n      #{Regexp.escape(warning)}$})
    expect(reports('reviews/*').map { |path| File.basename(path)[/_\d\d_.*/] })
      .to contain_exactly('_01_pi_done_m1.md', '_02_claude_anthropic_denied.md')
    fields, body = AgentCouncil.parse_front_matter(File.read(reports('reviews/*_claude_*').first))
    expect(fields.values_at('harness', 'provider', 'model')).to eq(%w[claude anthropic denied])
    expect(body).to include("| harness | claude |\n", 'Claude answer.')
    findings = reports('*_consolidated_claude_anthropic_split_findings.md')
    expect(findings.size).to eq(1), output_report
    findings_text = File.read(findings.first)
    expect(findings_text)
      .to include("- Consolidator warnings: #{warning.delete_prefix('Warning: ')}\n",
        "- #1 pi / done / m1\n", "- #2 claude / anthropic / denied\n")
    expect(File.read(File.join(bin_dir, 'consolidation_prompt')))
      .to include("## Report from #1 pi / done / m1\n", "## Report from #2 claude / anthropic / denied\n")
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].map { |a| a['harness'] }).to eq(%w[pi claude])
    expect(run['analysts'].map { |a| a['warnings'] })
      .to eq([nil, ['Claude Code refused 1 tool call: Bash (make)']])
    expect(run['consolidations'].map { |c| c['harness'] }).to eq(%w[claude])
    expect(run['consolidations'].first['warnings']).to eq(['Claude Code refused 1 tool call: Bash (make)'])
    expect(out.scan("      #{warning}\n").size).to eq(2), output_report # the analyst's and the consolidator's
    meta = File.read(reports('*_meta.md').first)
    meta_fields, = AgentCouncil.parse_front_matter(meta)
    expect(meta_fields['sources']).to eq(['#1 pi / done / m1', '#2 claude / anthropic / denied'])
    expect(meta).to include("| warnings | #{warning.delete_prefix('Warning: ')} |")
    expect(meta.scan(/^\| #.*$/))
      .to match([/\A#{source_row('#1 pi / done / m1')}\z/,
        /\A#{source_row('#2 claude / anthropic / denied')}\z/])
  end

  it "reports a failed agent's warnings, to the console, run.json, and the consolidator" do
    write_fake_claude
    agents = [{ 'harness' => 'pi', 'provider' => 'done', 'model' => 'm1' },
      { 'harness' => 'claude', 'provider' => 'anthropic', 'model' => 'stuck' }]
    consolidator = { 'harness' => 'claude', 'provider' => 'anthropic', 'model' => 'split' }
    config = { 'agents' => agents, 'consolidator' => consolidator }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(1), output_report
    reason = 'claude exited 1: Reached maximum number of turns (3)'
    warning = 'Claude Code refused 1 tool call: Bash (make)'
    expect(out).to match(
      %r{^  ✗ \S+  #2 claude / anthropic / stuck\n      #{Regexp.escape(reason)}\n      Warning: #{
        Regexp.escape(warning)}$}
    ), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].last.values_at('ok', 'error', 'warnings')).to eq([false, reason, [warning]])
    expect(File.read(File.join(bin_dir, 'consolidation_prompt')))
      .to include("- #2 claude / anthropic / stuck: #{reason}; warning: #{warning}\n")
  end

  # A fake codex. `codex exec` saves its argv, one argument per line, to
  # bin_dir/codex_argv_<model>, then answers by model: split with a split
  # report, anything else with a plain one, with a non-fatal error item
  # first.
  def write_fake_codex
    turn = JSON.generate(type: 'turn.completed', usage: { input_tokens: 1200, cached_input_tokens: 200,
                                                          cache_write_input_tokens: 0, output_tokens: 200 })
    stream = ->(text) do
      [{ type: 'thread.started', thread_id: '0' },
        { type: 'item.completed',
          item: { id: 'item_0', type: 'error', message: 'Model metadata not found' } },
        { type: 'item.completed', item: { id: 'item_1', type: 'agent_message', text: text } }]
        .map { |event| JSON.generate(event) }.push(turn).join("\n")
    end
    write_executable('codex', <<~SH)
      model=; prev=
      for arg in "$@"; do [ "$prev" = --model ] && model=$arg; prev=$arg; done
      printf '%s\\n' "$@" >"#{bin_dir}/codex_argv_$model"
      cat >/dev/null
      case $model in
        split) echo '#{stream.call(split_answer)}' ;;
        *) echo '#{stream.call('Codex answer.')}' ;;
      esac
    SH
  end

  it 'runs codex agents, the consolidator included' do
    write_fake_codex
    config = { 'agents'       => [{ 'harness' => 'codex', 'provider' => 'openai', 'model' => 'm1' }],
               'consolidator' => { 'harness' => 'codex', 'provider' => 'openai', 'model' => 'split' } }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    %w[m1 split].each do |model|
      argv = File.read(File.join(bin_dir, "codex_argv_#{model}")).lines(chomp: true)
      expect(argv.first(2)).to eq(%w[exec --json])
      expect(argv.each_cons(2)).to include(['--model', model])
    end
    fields, body = AgentCouncil.parse_front_matter(File.read(reports('reviews/*_codex_*').first))
    expect(fields.values_at('harness', 'provider', 'model')).to eq(%w[codex openai m1])
    expect(body).to include('Codex answer.')
    expect(out).to include('Warning: Codex reported an error: Model metadata not found')
    expect(reports('*_consolidated_codex_openai_split_findings.md').size).to eq(1), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].first['usage'])
      .to eq('input' => 1000, 'output' => 200, 'cache_read' => 200, 'cache_write' => 0)
    expect(run.values_at('known_cost', 'known_cost_runs')).to eq([nil, 0])
  end

  # A fake opencode. `opencode run` saves its argv, one argument per line,
  # and its OPENCODE_* variables and scaffolding file, to
  # bin_dir/opencode_*_<model>, and its stdin to
  # bin_dir/opencode_prompt_<model>, then answers by model: split with a split
  # report, anything else with a plain one.
  def write_fake_opencode
    stream = ->(text) do
      [{ type: 'step_start', part: { messageID: 'm1' } },
        { type: 'text', part: { messageID: 'm1', text: text } },
        { type: 'step_finish', part: { messageID: 'm1', reason: 'stop', cost: 0.25,
                                        tokens: { input: 1000, output: 150, reasoning: 50,
                                                  cache: { read: 200, write: 0 } } } }]
        .map { |event| JSON.generate(event) }.join("\n")
    end
    write_executable('opencode', <<~SH)
      model=; prev=
      for arg in "$@"; do [ "$prev" = --model ] && model=${arg#*/}; prev=$arg; done
      printf '%s\\n' "$@" >"#{bin_dir}/opencode_argv_$model"
      env | grep '^OPENCODE_' >"#{bin_dir}/opencode_env_$model"
      cat >"#{bin_dir}/opencode_prompt_$model"
      case $model in
        split) echo '#{stream.call(split_answer)}' ;;
        *) echo '#{stream.call('OpenCode answer.')}' ;;
      esac
    SH
  end

  it 'runs opencode agents, the consolidator included' do
    write_fake_opencode
    entry = { 'harness' => 'opencode', 'provider' => 'opencode-go' }
    config = { 'agents' => [entry.merge('model' => 'm1')], 'consolidator' => entry.merge('model' => 'split') }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council(env: { 'OPENCODE_PERMISSION' => '{"bash":"deny"}' })

    expect(status.exitstatus).to eq(0), output_report
    %w[m1 split].each do |model|
      argv = File.read(File.join(bin_dir, "opencode_argv_#{model}")).lines(chomp: true)
      expect(argv.first(3)).to eq(%w[run --format json])
      expect(argv.each_cons(2)).to include(['--model', "opencode-go/#{model}"])
      env = File.read(File.join(bin_dir, "opencode_env_#{model}"))
      expect(env).to include('OPENCODE_DB=', 'OPENCODE_CONFIG_CONTENT=')
      expect(env).to include('OPENCODE_PERMISSION={"bash":"deny"}')
      cfg_line = env.lines(chomp: true).find { |line| line.start_with?('OPENCODE_CONFIG_CONTENT=') }
      cfg = JSON.parse(cfg_line.delete_prefix('OPENCODE_CONFIG_CONTENT='))
      expect(cfg['instructions']).to eq([AgentCouncil::Harnesses::SCAFFOLD_PATH])
      expect(File.read(cfg['instructions'].first, encoding: 'UTF-8'))
        .to eq(AgentCouncil::Harnesses.scaffold_text)
    end
    expect(File.read(File.join(bin_dir, 'opencode_prompt_m1'))).to include('Question?')
    fields, body = AgentCouncil.parse_front_matter(File.read(reports('reviews/*_opencode_*').first))
    expect(fields.values_at('harness', 'provider', 'model')).to eq(%w[opencode opencode-go m1])
    expect(body).to include('OpenCode answer.')
    expect(reports('*_consolidated_opencode_opencode-go_split_findings.md').size).to eq(1), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].first['usage'])
      .to eq('input' => 1000, 'output' => 200, 'cache_read' => 200, 'cache_write' => 0, 'cost' => 0.25)
  end

  # A fake agy. Saves its argv, one argument per line, to
  # bin_dir/agy_argv_<model>, and its stdin to bin_dir/agy_stdin_<model>, then
  # answers by model: split with a split report, anything else with a plain
  # one.
  def write_fake_agy
    stream = ->(text) do
      [{ event: 'init', conversation_id: 'c1', init: { model: 'm1', cwd: '/repo', tools: [] } },
        { event:       'step_update',
          step_update: { conversation_id: 'c1', step_index: 1, state: 'DONE',
                         step_type: 'agent_response', text_delta: text } },
        { event:  'result',
          result: { conversation_id: 'c1', status: 'SUCCESS', response: text, num_turns: 1,
                    usage: { input_tokens: 1000, output_tokens: 200, thinking_tokens: 50,
                             cache_read_tokens: 300, total_tokens: 1200 } } }]
        .map { |event| JSON.generate(event) }.join("\n")
    end
    write_executable('agy', <<~SH)
      model=; prev=
      for arg in "$@"; do [ "$prev" = --model ] && model=$arg; prev=$arg; done
      printf '%s\\n' "$@" >"#{bin_dir}/agy_argv_$model"
      cat >"#{bin_dir}/agy_stdin_$model"
      case $model in
        split) echo '#{stream.call(split_answer)}' ;;
        *) echo '#{stream.call('Antigravity answer.')}' ;;
      esac
    SH
  end

  it 'runs agy agents, the consolidator included' do
    write_fake_agy
    entry = { 'harness' => 'agy', 'provider' => 'google' }
    config = { 'agents' => [entry.merge('model' => 'm1')], 'consolidator' => entry.merge('model' => 'split') }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    %w[m1 split].each do |model|
      argv = File.read(File.join(bin_dir, "agy_argv_#{model}")).lines(chomp: true)
      expect(argv.each_cons(2)).to include(['--input-format', 'stream-json'],
        ['--output-format', 'stream-json'], ['--model', model],
        ['--settings', AgentCouncil::Harnesses::AntigravityHarness::SETTINGS])
      expect(argv).to include('--disable-slash-commands')
      stdin = JSON.parse(File.read(File.join(bin_dir, "agy_stdin_#{model}")))
      expect(stdin['event']).to eq('user')
      expect(stdin.dig('message', 'content')).to start_with(AgentCouncil::Harnesses.scaffold_text)
    end
    expect(JSON.parse(File.read(File.join(bin_dir, 'agy_stdin_m1'))).dig('message', 'content'))
      .to include('Question?')
    fields, body = AgentCouncil.parse_front_matter(File.read(reports('reviews/*_agy_*').first))
    expect(fields.values_at('harness', 'provider', 'model')).to eq(%w[agy google m1])
    expect(body).to include('Antigravity answer.')
    expect(reports('*_consolidated_agy_google_split_findings.md').size).to eq(1), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].first['usage'])
      .to eq('input' => 1000, 'output' => 200, 'cache_read' => 300, 'cache_write' => 0)
    expect(run.values_at('known_cost', 'known_cost_runs')).to eq([nil, 0])
  end

  # A fake omp. Saves its argv (NUL-delimited) to bin_dir/omp_argv_<model>,
  # and its stdin to bin_dir/omp_stdin_<model> (with '/' in model replaced by
  # '_'), then answers by model: split with a split report, anything else
  # with a plain one.
  def write_fake_omp
    stream = ->(text) do
      [{ type: 'session', version: 3, id: 's1', timestamp: '2026-12-03T00:00:00Z', cwd: '/repo' },
        { type:    'message_end',
          message: { role: 'assistant', content: [{ type: 'text', text: text }],
                     stopReason: 'stop',
                     usage: { input: 1000, output: 200, cacheRead: 100, cacheWrite: 50,
                              cost: { total: 0.05 } } } }]
        .map { |event| JSON.generate(event) }.join("\n")
    end
    write_executable('omp', <<~SH)
      model=; prev=
      for arg in "$@"; do [ "$prev" = --model ] && model=${arg#*/}; prev=$arg; done
      safe=$(printf '%s' "$model" | tr '/' '_')
      printf '%s\\0' "$@" >"#{bin_dir}/omp_argv_$safe"
      cat >"#{bin_dir}/omp_stdin_$safe"
      case $model in
        split) echo '#{stream.call(split_answer)}' ;;
        *) echo '#{stream.call('OhMyPi answer.')}' ;;
      esac
    SH
  end

  it 'runs omp agents, the consolidator included' do
    write_fake_omp
    entry = { 'harness' => 'omp', 'provider' => 'openai-codex' }
    config = { 'agents' => [entry.merge('model' => 'm1')], 'consolidator' => entry.merge('model' => 'split') }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    %w[m1 split].each do |model|
      argv = File.read(File.join(bin_dir, "omp_argv_#{model}")).split("\0")
      expect(argv).to include('-p', '--allow-home', '--no-session', '--no-title', '--no-lsp', '--no-pty')
      expect(argv.each_cons(2)).to include(['--mode', 'json'], ['--model', "openai-codex/#{model}"],
        ['--tools', AgentCouncil::Harnesses::OmpHarness::TOOLS],
        ['--append-system-prompt', AgentCouncil::Harnesses::SCAFFOLD_PATH])
    end
    expect(File.read(File.join(bin_dir, 'omp_stdin_m1'))).to include('Question?')
    fields, body = AgentCouncil.parse_front_matter(File.read(reports('reviews/*_omp_*').first))
    expect(fields.values_at('harness', 'provider', 'model')).to eq(%w[omp openai-codex m1])
    expect(body).to include('OhMyPi answer.')
    expect(reports('*_consolidated_omp_openai-codex_split_findings.md').size).to eq(1), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].first['usage'])
      .to eq('input' => 1000, 'output' => 200, 'cache_read' => 100, 'cache_write' => 50, 'cost' => 0.05)
  end

  # A fake copilot. Saves its argv (NUL-delimited) to bin_dir/copilot_argv_<model>,
  # and its stdin to bin_dir/copilot_stdin_<model>, then answers by model: split
  # with a split report, anything else with a plain one.
  def write_fake_copilot
    stream = ->(text) do
      [{ type: 'session.tools_updated', data: { model: 'm1' } },
        { type: 'assistant.message',
          data: { messageId: 'm1', content: text, phase: 'final_answer', outputTokens: 20 } },
        { type: 'result', sessionId: 's1', exitCode: 0, usage: { premiumRequests: 1 } }]
        .map { |event| JSON.generate(event) }.join("\n")
    end
    write_executable('copilot', <<~SH)
      model=; prev=
      for arg in "$@"; do [ "$prev" = --model ] && model=$arg; prev=$arg; done
      printf '%s\\0' "$@" >"#{bin_dir}/copilot_argv_$model"
      cat >"#{bin_dir}/copilot_stdin_$model"
      case $model in
        split) echo '#{stream.call(split_answer)}' ;;
        *) echo '#{stream.call('Copilot answer.')}' ;;
      esac
    SH
  end

  it 'runs copilot agents, the consolidator included' do
    write_fake_copilot
    entry = { 'harness' => 'copilot', 'provider' => 'github-copilot' }
    config = { 'agents' => [entry.merge('model' => 'm1')], 'consolidator' => entry.merge('model' => 'split') }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    %w[m1 split].each do |model|
      argv = File.read(File.join(bin_dir, "copilot_argv_#{model}")).split("\0")
      expect(argv).to include('--no-auto-update', '--no-color', '--no-ask-user',
        '--no-remote-export', '--allow-tool=shell', '--deny-tool=write')
      expect(argv.each_cons(2)).to include(%w[--output-format json], ['--model', model])
    end
    stdin = File.read(File.join(bin_dir, 'copilot_stdin_m1'))
    expect(stdin).to start_with(AgentCouncil::Harnesses.scaffold_text)
    expect(stdin).to include('Question?')
    fields, body = AgentCouncil.parse_front_matter(File.read(reports('reviews/*_copilot_*').first))
    expect(fields.values_at('harness', 'provider', 'model')).to eq(%w[copilot github-copilot m1])
    expect(body).to include('Copilot answer.')
    expect(reports('*_consolidated_copilot_github-copilot_split_findings.md').size).to eq(1), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].first['usage']).to be_nil
    expect(run.values_at('known_cost', 'known_cost_runs')).to eq([nil, 0])
  end

  # A fake cursor `agent`. Saves its argv (NUL-delimited) to bin_dir/cursor_argv_<model>,
  # and its stdin to bin_dir/cursor_stdin_<model>, then answers by model: split
  # with a split report, anything else with a plain one (plus a rejected shell call).
  def write_fake_cursor
    stream = ->(text, rejected: false) do
      events = [{ type: 'system', subtype: 'init', model: 'm1' }]
      if rejected
        events << { type: 'assistant',
                    message: { role: 'assistant', content: [{ type: 'text', text: 'Checking...' }] } }
        events << { type: 'tool_call', subtype: 'completed',
                    tool_call: { shellToolCall: { args:   { command: 'pwd' },
                                                  result: { rejected: { command: 'pwd' } } } } }
      end
      events << { type: 'assistant',
                  message: { role: 'assistant', content: [{ type: 'text', text: text }] } }
      events << { type: 'result', subtype: 'success', is_error: false,
                  result: rejected ? "Checking...#{text}" : text,
                  usage: { inputTokens: 1200, outputTokens: 250, cacheReadTokens: 300,
                           cacheWriteTokens: 0 } }
      events.map { |event| JSON.generate(event) }.join("\n")
    end
    write_executable('agent', <<~SH)
      model=; prev=
      for arg in "$@"; do [ "$prev" = --model ] && model=$arg; prev=$arg; done
      printf '%s\\0' "$@" >"#{bin_dir}/cursor_argv_$model"
      cat >"#{bin_dir}/cursor_stdin_$model"
      case $model in
        split) echo '#{stream.call(split_answer)}' ;;
        *) echo '#{stream.call('Cursor answer.', rejected: true)}' ;;
      esac
    SH
  end

  it 'runs cursor agents, the consolidator included' do
    write_fake_cursor
    entry = { 'harness' => 'cursor', 'provider' => 'cursor' }
    config = { 'agents' => [entry.merge('model' => 'm1')], 'consolidator' => entry.merge('model' => 'split') }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    %w[m1 split].each do |model|
      argv = File.read(File.join(bin_dir, "cursor_argv_#{model}")).split("\0")
      expect(argv).to include('-p')
      expect(argv.each_cons(2)).to include(%w[--output-format stream-json], %w[--mode ask],
        ['--model', model])
      expect(argv).not_to include('--trust', '-f', '--force', '--yolo')
    end
    stdin = File.read(File.join(bin_dir, 'cursor_stdin_m1'))
    expect(stdin).to start_with(AgentCouncil::Harnesses.scaffold_text)
    expect(stdin).to include('Question?')
    fields, body = AgentCouncil.parse_front_matter(File.read(reports('reviews/*_cursor_*').first))
    expect(fields.values_at('harness', 'provider', 'model')).to eq(%w[cursor cursor m1])
    expect(body).to include('Cursor answer.')
    expect(body).not_to include('Checking...')
    expect(reports('*_consolidated_cursor_cursor_split_findings.md').size).to eq(1), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].first['usage'])
      .to eq('input' => 1200, 'output' => 250, 'cache_read' => 300, 'cache_write' => 0)
    expect(run['analysts'].first['warnings']).to eq(['Cursor Agent refused 1 tool call: shell (pwd)'])
    expect(run.values_at('known_cost', 'known_cost_runs')).to eq([nil, 0])
  end

  # A fake `muse`. Saves its argv (NUL-delimited) to bin_dir/muse_argv_<model>,
  # copies the --prompt-file contents to bin_dir/muse_prompt_<model>, and saves
  # stdin to bin_dir/muse_stdin_<model>, then answers by model: split with a
  # split report, anything else with a plain one (plus a rejected bash call).
  def write_fake_muse
    stream = ->(text, rejected: false) do
      events = []
      if rejected
        events << { payload_type: 'run.output.delta',
                    payload:      { kind: 'run_output_delta', text: 'Checking...' } }
        events << { payload_type: 'task.lifecycle.proposed',
                    payload:      { event: { kind: 'proposed', task_id: 't1', task_kind: 'tool.bash' } } }
        events << { payload_type: 'task.lifecycle.rejected',
                    payload:      { event: { kind: 'rejected', task_id: 't1', reason: 'needs approval' } } }
        events << { payload_type: 'tool.result',
                    payload:      { kind: 'tool_result', text: 'tool denied: needs approval' } }
      end
      events << { payload_type: 'run.output.delta', payload: { kind: 'run_output_delta', text: text } }
      events << { payload_type: 'run.usage',
                  payload:      { kind:   'run_usage',
                                  models: [{ model: 'm1', input_tokens: 1500, cached_tokens: 300,
                                             output_tokens: 250, reasoning_tokens: 50 }] } }
      events << { payload_type: 'run.terminal.completed',
                  payload:      { kind: 'run_terminal', terminal: 'completed', reason: nil,
                                  text: rejected ? "Checking...#{text}" : text } }
      events.map { |event| JSON.generate(event) }.join("\n")
    end
    write_executable('muse', <<~SH)
      model=; prompt_file=; prev=
      for arg in "$@"; do
        [ "$prev" = --model ] && model=$arg
        [ "$prev" = --prompt-file ] && prompt_file=$arg
        prev=$arg
      done
      printf '%s\\0' "$@" >"#{bin_dir}/muse_argv_$model"
      [ -n "$prompt_file" ] && cp "$prompt_file" "#{bin_dir}/muse_prompt_$model"
      cat >"#{bin_dir}/muse_stdin_$model"
      case $model in
        split) echo '#{stream.call(split_answer)}' ;;
        stopped) echo 'received SIGTERM; flushed session logs' >&2; exit 143 ;;
        *) echo '#{stream.call('Muse answer.', rejected: true)}' ;;
      esac
    SH
  end

  it 'runs muse agents, the consolidator included' do
    write_fake_muse
    entry = { 'harness' => 'muse', 'provider' => 'meta' }
    config = { 'agents' => [entry.merge('model' => 'm1')], 'consolidator' => entry.merge('model' => 'split') }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    %w[m1 split].each do |model|
      argv = File.read(File.join(bin_dir, "muse_argv_#{model}")).split("\0")
      expect(argv.first).to eq('exec')
      expect(argv).to include('--json', '--no-session-log',
        '--disable-request-user-input', '--disable-reminders')
      expect(argv.each_cons(2)).to include(['--model', model])
      expect(argv).not_to include('--disable-write', '--trust-workspace', '--disable-approval',
        '--disable-sandbox', '--yolo')
      expect(File.read(File.join(bin_dir, "muse_stdin_#{model}"))).to eq('')
    end
    prompt = File.read(File.join(bin_dir, 'muse_prompt_m1'))
    expect(prompt).to start_with(AgentCouncil::Harnesses.scaffold_text)
    expect(prompt).to include('Question?')
    fields, body = AgentCouncil.parse_front_matter(File.read(reports('reviews/*_muse_*').first))
    expect(fields.values_at('harness', 'provider', 'model')).to eq(%w[muse meta m1])
    expect(body).to include('Muse answer.')
    expect(body).not_to include('Checking...')
    expect(reports('*_consolidated_muse_meta_split_findings.md').size).to eq(1), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    expect(run['analysts'].first['usage'])
      .to eq('input' => 1200, 'output' => 250, 'cache_read' => 300, 'cache_write' => 0)
    expect(run['analysts'].first['warnings']).to eq(['Muse refused 1 tool call: bash (needs approval)'])
    expect(run.values_at('known_cost', 'known_cost_runs')).to eq([nil, 0])
  end

  # muse catches SIGTERM, says so on stderr, and exits 143.
  it 'names the signal that stopped a muse agent, which exits 143 rather than by the signal' do
    write_fake_muse
    entry = { 'harness' => 'muse', 'provider' => 'meta' }
    config = { 'agents'       => [entry.merge('model' => 'm1'), entry.merge('model' => 'stopped')],
               'consolidator' => entry.merge('model' => 'split') }
    File.write(File.join(work_dir, 'config.yml'), YAML.dump(config))

    status = run_council

    expect(status.exitstatus).to eq(1), output_report
    expect(out).to match(
      %r{^  ✗ \d\d:\d\d:\d\d  #2 muse / meta / stopped\n      muse exited 143: stopped by SIGTERM$}
    ), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    stopped = run['analysts'].find { |analyst| analyst['model'] == 'stopped' }
    expect(stopped['error']).to eq('muse exited 143: stopped by SIGTERM')
  end

  it 'writes the run dir under --output-dir when given' do
    write_config(%w[done])

    status = run_council(args: %w[-o out/council prompt.md config.yml])

    expect(status.exitstatus).to eq(0), output_report
    expect(out).to match(%r{^Run Dir:     out/council/\d{4}-\d\d-\d\d/\d\d-\d\d-\d\d$}), output_report
    expect(Dir.glob('out/council/*/*/reviews/*.md', base: work_dir).size).to eq(1)
    expect(File).not_to exist(File.join(work_dir, 'agent-council-reports'))
  end

  describe '--consolidate' do
    # A finished run without consolidation, then its config copy given the
    # consolidator `provider`. Returns the run dir, relative to work_dir.
    def finished_run(consolidator, analysts: %w[done done])
      write_config(analysts)
      expect(run_council.exitstatus).to eq(analysts.include?('fails') ? 1 : 0), output_report
      run_dir = Dir.glob('agent-council-reports/*/*', base: work_dir).first
      config = YAML.load_file(File.join(work_dir, run_dir, 'config.yml'))
      config['consolidator'] = { 'harness' => 'pi', 'provider' => consolidator, 'model' => 'c' }
      File.write(File.join(work_dir, run_dir, 'config.yml'), YAML.dump(config))
      run_dir
    end

    def reviews_snapshot = reports('reviews/*.md').to_h { |path| [path, File.read(path)] }

    it 'consolidates under Claude Code, with its warnings' do
      write_fake_claude
      run_dir = finished_run('done')
      config_path = File.join(work_dir, run_dir, 'config.yml')
      consolidator = { 'harness' => 'claude', 'provider' => 'anthropic', 'model' => 'split' }
      config = YAML.load_file(config_path).merge('consolidator' => consolidator)
      File.write(config_path, YAML.dump(config))

      status = run_council(args: ['--consolidate', run_dir])

      expect(status.exitstatus).to eq(0), output_report
      expect(out).to include("Configured Consolidator Agent:\n  claude / anthropic / split\n")
      expect(out).to include("\n      Warning: Claude Code refused 1 tool call: Bash (make)\n")
      expect(reports('*_consolidated_claude_anthropic_split_findings.md').size).to eq(1), output_report
      run = JSON.parse(File.read(reports('run.json').first))
      expect(run['consolidations'].last.values_at('harness', 'provider', 'warnings'))
        .to eq(['claude', 'anthropic', ['Claude Code refused 1 tool call: Bash (make)']])
    end

    it 'appends and prints the proposed follow-up command on --consolidate' do
      run_dir = finished_run('split_full')

      status = run_council(args: ['--consolidate', run_dir])

      expect(status.exitstatus).to eq(0), output_report
      expected_cmd = "agent-council #{run_dir}/prompt.md config.yml"
      findings = File.read(reports('*_findings.md').first, encoding: 'UTF-8')
      expect(findings).to end_with("\n\nProposed command:\n\n```sh\n#{expected_cmd}\n```\n")
      expect(out).to include("  Proposed command:\n#{expected_cmd}\n")
    end

    it 'consolidates an existing run in place, running no analysts' do
      run_dir = finished_run('done')
      reviews = reviews_snapshot

      status = run_council(args: ['--consolidate', run_dir])

      expect(status.exitstatus).to eq(0), output_report
      expect(out).to match(/^  ✓   \d\d:\d\d:\d\d  pi \/ done \/ c  #{usage_cell}$/),
        output_report
      expect(out).to include('--- Consolidation complete ---')
      expect(out).to include(
        "Working Dir: #{File.realpath(work_dir)}\nConfig:      #{run_dir}/config.yml\n" \
          "Prompt:      #{run_dir}/prompt.md\nRun Dir:     #{run_dir}\n",
        "Configured Consolidator Agent:\n  pi / done / c\n\n" \
          "Run this in another terminal to see (sub)process statuses:\nagent-council-ps #{status.pid}\n\n" \
          "Consolidation Report (in #{run_dir}, from 2 reviews):\n"
      )
      expect(out).to match(%r{from 2 reviews\):\n  - pid \d+  pi / done / c\n}), output_report
      expect(Dir.glob('agent-council-reports/*/*', base: work_dir)).to eq([run_dir])
      expect(reviews_snapshot).to eq(reviews)
      consolidated = reports('*consolidated*.md')
      run_stamp = run_dir.delete_prefix('agent-council-reports/').tr('/', '-')
      expect(consolidated.map { |path| File.basename(path) })
        .to eq(["#{run_stamp}_prompt_consolidated_pi_done_c.md"])
      text = File.read(consolidated.first, encoding: 'UTF-8')
      expect(text).to include("### Prompt: #{File.join(run_dir, 'prompt.md')}")
      fields, = AgentCouncil.parse_front_matter(text)
      analyst, = AgentCouncil.parse_front_matter(File.read(reports('reviews/*.md').first, encoding: 'UTF-8'))
      expect(fields['timestamp']).to eq(analyst['timestamp']) # the run's
      expect(fields['project_root']).to eq(analyst['project_root'])
      expect(text).to include("| project_root | #{analyst['project_root']} |")
      expect(fields['consolidated_at']).to be >= fields['timestamp']
      expect(text).to match(/^#{source_row('#1 pi / done / m1')}$/)
      expect(leftover_scratch_dirs).to be_empty
    end

    it 'refuses to consolidate again once the report has been split' do
      run_dir = finished_run('split')
      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      expect(reports('*_findings.md').size).to eq(1)

      status = run_council(args: ['--consolidate', run_dir])

      expect(status.exitstatus).not_to eq(0)
      expect(err).to match(/Consolidated report already exists: .*_findings\.md/)
      expect(reports('*consolidated*.md').size).to eq(2)
    end

    it 'omits project_root cleanly when consolidating an older run without it' do
      run_dir = finished_run('split')
      reports('reviews/*.md').each do |path|
        fields, body = AgentCouncil.parse_front_matter(File.read(path, encoding: 'UTF-8'))
        fields.delete('project_root')
        File.write(path, AgentCouncil.with_front_matter(fields, body))
      end

      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      findings = File.read(reports('*_findings.md').first, encoding: 'UTF-8')
      meta = File.read(reports('*_meta.md').first, encoding: 'UTF-8')
      fields, = AgentCouncil.parse_front_matter(meta)
      expect(fields).not_to have_key('project_root')
      expect(meta).not_to include('| project_root |')
      expect(findings).not_to include('- Project Root:')
    end

    it 'ignores blank and non-string project_root values in analyst front matter' do
      run_dir = finished_run('split')
      bad_values = ['   ', %w[not a string]]
      reports('reviews/*.md').each_with_index do |path, i|
        fields, body = AgentCouncil.parse_front_matter(File.read(path, encoding: 'UTF-8'))
        fields['project_root'] = bad_values[i % bad_values.size]
        File.write(path, AgentCouncil.with_front_matter(fields, body))
      end

      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      findings = File.read(reports('*_findings.md').first, encoding: 'UTF-8')
      meta = File.read(reports('*_meta.md').first, encoding: 'UTF-8')
      fields, = AgentCouncil.parse_front_matter(meta)
      expect(fields).not_to have_key('project_root')
      expect(meta).not_to include('| project_root |')
      expect(findings).not_to include('- Project Root:')
    end

    it 'takes a normalized project_root from the first report that has a valid one' do
      run_dir = finished_run('split')
      first_report, second_report = reports('reviews/*.md')
      fields1, body1 = AgentCouncil.parse_front_matter(File.read(first_report, encoding: 'UTF-8'))
      fields1.delete('project_root')
      File.write(first_report, AgentCouncil.with_front_matter(fields1, body1))
      fields2, body2 = AgentCouncil.parse_front_matter(File.read(second_report, encoding: 'UTF-8'))
      fields2['project_root'] = "  ~/code/\nmy-app  "
      File.write(second_report, AgentCouncil.with_front_matter(fields2, body2))

      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      findings = File.read(reports('*_findings.md').first, encoding: 'UTF-8')
      meta = File.read(reports('*_meta.md').first, encoding: 'UTF-8')
      fields, = AgentCouncil.parse_front_matter(meta)
      expect(fields['project_root']).to eq('~/code/ my-app')
      expect(meta).to include('| project_root | ~/code/ my-app |')
      expect(findings).to include("\n- Project Root: ~/code/ my-app\n")
    end

    it 'adds the consolidation to run.json, or warns when there is none' do
      run_dir = finished_run('done')
      run_path = File.join(work_dir, run_dir, 'run.json')
      expect(JSON.parse(File.read(run_path))['consolidations']).to eq([])

      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      data = JSON.parse(File.read(run_path))
      expect(data['consolidations'].map { |entry| entry.values_at('provider', 'ok') }).to eq([['done', true]])
      expect(data['total_usage']['input']).to eq(3000)

      File.delete(run_path)
      File.delete(*reports('*consolidated*.md'))
      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      expect(err).to include("No readable run.json in #{run_dir}, " \
        "so this consolidation won't be recorded in one")
      expect(File).not_to exist(run_path)
      expect(reports('*consolidated*.md').size).to eq(1)
    end

    it 'appends to commands.json (preserving extra keys), or warns and skips on missing/bad files' do
      run_dir = finished_run('done')
      cmd_path = File.join(work_dir, run_dir, 'commands.json')
      initial = JSON.parse(File.read(cmd_path))
      expect(initial['analysts'].size).to eq(2)
      expect(initial['consolidations']).to eq([])
      File.write(cmd_path, "#{JSON.pretty_generate(initial.merge('custom_note' => 'keep'))}\n")

      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      updated = JSON.parse(File.read(cmd_path))
      expect(updated['custom_note']).to eq('keep')
      expect(updated['consolidations'].size).to eq(1)
      expect(updated['consolidations'].first['argv']).to eq(
        AgentCouncil::Harnesses::PiHarness.argv('done', 'c')
      )
      meta_fields, = AgentCouncil.parse_front_matter(File.read(reports('*consolidated*.md').first))
      expect(updated['consolidations'].first['consolidated_at'])
        .to eq(AgentCouncil.iso_timestamp(meta_fields['consolidated_at']))

      # Malformed or wrong-entry-shape commands.json is warned up front and left byte-unchanged.
      [
        "{not valid json\n",
        "{\"analysts\": [\"bad\"], \"consolidations\": []}\n",
        "{\"analysts\": [{\"agent_index\": \"1\"}], \"consolidations\": []}\n",
      ].each do |bad|
        File.delete(*reports('*consolidated*.md'))
        File.write(cmd_path, bad)
        expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
        expect(err).to include("Invalid #{File.join(run_dir, 'commands.json')}")
        expect(File.read(cmd_path)).to eq(bad)
      end

      # Missing commands.json is warned up front and not created.
      File.delete(*reports('*consolidated*.md'))
      File.delete(cmd_path)
      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      expect(err).to include("No commands.json in #{run_dir}, " \
        "so this consolidation won't be recorded in one")
      expect(File).not_to exist(cmd_path)
    end

    it 'consolidates a run dir that has been moved' do
      run_dir = finished_run('done')
      moved = File.join(tmp_root, 'moved-run')
      FileUtils.mv(File.join(work_dir, run_dir), moved)

      status = run_council(args: ['--consolidate', moved])

      expect(status.exitstatus).to eq(0), output_report
      expect(Dir.children(moved).grep(/_consolidated_pi_done_c\.md\z/).size).to eq(1)
    end

    it 'tells the consolidator which configured agents have no report, and why when run.json says' do
      run_dir = finished_run('capture', analysts: %w[done fails])

      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      expect(out).to include("Consolidation Report (in #{run_dir}, from 1 review):\n")
      expect(File.read(captured_path, encoding: 'UTF-8')).to end_with(
        "# Agents without a report\n\n- #2 pi / fails / m2: pi exited 1: boom\n"
      )
    end

    it "says why isn't known when run.json is missing" do
      run_dir = finished_run('capture', analysts: %w[done fails])
      File.delete(File.join(work_dir, run_dir, 'run.json'))

      expect(run_council(args: ['--consolidate', run_dir]).exitstatus).to eq(0), output_report
      expect(File.read(captured_path, encoding: 'UTF-8')).to end_with(
        "# Agents without a report\n\n- #2 pi / fails / m2: #{AgentCouncil::MISSING_REPORT_REASON}\n"
      )
    end

    it 'exits 1, writing no report but recording the failure in run.json, when the consolidation fails' do
      run_dir = finished_run('fails')

      status = run_council(args: ['--consolidate', run_dir])

      expect(status.exitstatus).to eq(1), output_report
      expect(out).to match(failed_result('pi / fails / c')), output_report
      expect(out).to include('--- Consolidation error ---')
      expect(reports('*consolidated*.md')).to be_empty
      consolidations = JSON.parse(File.read(File.join(work_dir, run_dir, 'run.json')))['consolidations']
      expect(consolidations.map { |run| run.delete('duration_seconds') }).to all(be_a(Numeric))
      expect(consolidations).to eq([{ 'harness' => 'pi', 'provider' => 'fails', 'model' => 'c', 'ok' => false,
        'error' => 'pi exited 1: boom', 'usage' => nil }])
    end

    it 'stops quietly on Ctrl-C, writing nothing' do
      run_dir = finished_run('dies')

      status = run_council(started: 1, args: ['--consolidate', run_dir]) { |pid| Process.kill('INT', -pid) }

      expect_died_by(status, 'INT')
      expect_quiet_interrupt
      expect(reports('*consolidated*.md')).to be_empty
      expect(leftover_scratch_dirs).to be_empty
      expect_agents_terminated(1)
    end
  end

  it 'tells the consolidator which agents failed, and why' do
    write_config(%w[done fails], consolidator: 'capture')

    expect(run_council.exitstatus).to eq(1), output_report
    captured = File.read(captured_path, encoding: 'UTF-8')
    expect(captured).to include('## Report from #1 pi / done / m1')
    expect(captured)
      .to end_with("# Agents without a report\n\n- #2 pi / fails / m2: pi exited 1: boom\n")
  end

  # Pre-claims every run dir name until run_council's exit deadline, so the
  # run must take a suffixed one, whatever second it starts in.
  it 'suffixes a taken run dir name, in report filenames too' do
    write_config(%w[done], consolidator: 'done')
    now = Time.now
    taken = (0..(exit_timeout * timeout_scale)).map { |s| (now + s).strftime('%Y-%m-%d/%H-%M-%S') }
    taken.each { |name| FileUtils.mkdir_p(File.join(work_dir, 'agent-council-reports', name)) }

    status = run_council

    expect(status.exitstatus).to eq(0), output_report
    run_dirs = Dir.glob('*/*', base: File.join(work_dir, 'agent-council-reports')) - taken
    expect(run_dirs.size).to eq(1), run_dirs.inspect
    run_dir = run_dirs.first
    expect(taken.map { |name| "#{name}-2" }).to include(run_dir)
    expect(out).to include("Run Dir:     #{File.join('agent-council-reports', run_dir)}")
    expect(out.index('Run Dir:')).to be < out.index('Started Agents:') # printed at startup
    day, run_name = run_dir.split('/')
    [*reports('reviews/*.md'), *reports('*consolidated*.md')].each do |path|
      expect(path).to start_with(File.join(work_dir, 'agent-council-reports', run_dir, ''))
      expect(File.basename(path)).to start_with("#{day}-#{run_name}_prompt_")
    end
    expect(File.symlink?(File.join(work_dir, 'agent-council-reports', 'latest'))).to be(false)
  end

  # Under a non-UTC zone, so the stamp carries a nonzero offset.
  it 'writes report timestamps that parse as Time' do
    write_config(%w[done], consolidator: 'done')

    status = run_council(env: { 'TZ' => 'Asia/Bangkok' })

    expect(status.exitstatus).to eq(0), output_report
    [*reports('reviews/*.md'), *reports('*consolidated*.md')].each do |path|
      fields, = AgentCouncil.parse_front_matter(File.read(path, encoding: 'UTF-8'))
      expect(fields['timestamp']).to be_a(Time), path
      expect(fields['timestamp'].utc_offset).to eq(7 * 3600)
    end
    consolidated_text = File.read(reports('*consolidated*.md').first, encoding: 'UTF-8')
    consolidated, = AgentCouncil.parse_front_matter(consolidated_text)
    expect(consolidated['consolidated_at']).to be_a(Time)
    expect(consolidated['consolidated_at'].utc_offset).to eq(7 * 3600)
  end

  # Under LANG=C (or LANG unset) Ruby's default external encoding is
  # US-ASCII, but reports and pi's output are UTF-8.
  it 'consolidates non-ASCII reports under a non-UTF-8 locale' do
    write_config(%w[utf8 escaped], consolidator: 'utf8')

    status = run_council(env: { 'LANG' => 'C', 'LC_ALL' => nil, 'LC_CTYPE' => nil })

    expect(status.exitstatus).to eq(0), output_report
    expect(err).not_to match(/:\d+:in /), output_report # a backtrace line
    expect(out).to match(/^  ✓   \d\d:\d\d:\d\d  pi \/ utf8 \/ c  #{usage_cell}$/),
      output_report
    expect(out).to include('Reviews (in ', '2/2 succeeded')
    consolidated = reports('*consolidated*.md')
    expect(consolidated.size).to eq(1)
    expect(File.read(consolidated.first, encoding: 'UTF-8')).to include(non_ascii_answer)
  end

  it 'stops quietly on Ctrl-C, keeping finished reports and removing scratch dirs' do
    write_config(%w[done dies dies dies])

    interrupted_at = nil
    status = run_council(started: 3) do |pid|
      wait_until(5, 'the finished report') { reports('reviews/*.md').size == 1 }
      interrupted_at = monotonic_now
      Process.kill('INT', -pid)
    end

    expect_died_by(status, 'INT')
    expect(monotonic_now - interrupted_at).to be < grace # didn't wait out the grace period
    expect_quiet_interrupt
    expect(out).not_to include('✗')
    expect(reports('reviews/*.md').size).to eq(1)
    expect(leftover_scratch_dirs).to be_empty
    expect_agents_terminated(3)
    commands = JSON.parse(File.read(reports('commands.json').first))
    expect(commands['analysts'].map { |entry| entry['agent_index'] }).to eq([1, 2, 3, 4])
    expect(reports('commands.json.*.tmp')).to be_empty
  end

  it 'writes commands.json for analysts (including failures) and consolidators without leaking env secrets' do
    write_config(%w[done fails], consolidator: 'split')

    status = run_council(env: { 'SUPER_SECRET_API_KEY' => 'do-not-record' })

    expect(status.exitstatus).to eq(1), output_report
    commands = JSON.parse(File.read(reports('commands.json').first))
    expect(commands['analysts'].map { |e| e.values_at('agent_index', 'harness', 'provider', 'model') })
      .to eq([[1, 'pi', 'done', 'm1'], [2, 'pi', 'fails', 'm2']])
    commands['analysts'].each do |entry|
      expect(entry['argv']).to eq(AgentCouncil::Harnesses::PiHarness.argv(entry['provider'], entry['model']))
      expect(entry['env'].keys).to eq(['TMPDIR'])
      expect(entry['env']).not_to have_key('SUPER_SECRET_API_KEY')
    end
    expect(commands['consolidations'].size).to eq(1)
    consol = commands['consolidations'].first
    expect(consol['argv']).to eq(AgentCouncil::Harnesses::PiHarness.argv('split', 'c'))
    meta_fields, = AgentCouncil.parse_front_matter(File.read(reports('*_meta.md').first))
    expect(consol['consolidated_at']).to eq(AgentCouncil.iso_timestamp(meta_fields['consolidated_at']))
  end

  it 'keeps commands.json consolidations aligned with run.json when all analysts fail' do
    write_config(%w[fails], consolidator: 'done')

    status = run_council

    expect(status.exitstatus).to eq(1), output_report
    run = JSON.parse(File.read(reports('run.json').first))
    commands = JSON.parse(File.read(reports('commands.json').first))
    expect(commands['consolidations'].size).to eq(run['consolidations'].size)
    expect(commands['consolidations'].first.values_at('argv', 'env')).to eq([nil, nil])
    expect(commands['consolidations'].first['error']).to include('no reports found')
  end

  it 'stops quietly on Ctrl-C during consolidation' do
    write_config(%w[done], consolidator: 'dies')

    interrupted_at = nil
    status = run_council(started: 1) do |pid|
      interrupted_at = monotonic_now
      Process.kill('INT', -pid)
    end

    expect_died_by(status, 'INT')
    expect(monotonic_now - interrupted_at).to be < grace
    expect_quiet_interrupt
    # The signal may arrive before or after the consolidator's pid line.
    heading = %r{\nConsolidation Report \(in agent-council-reports/[^)]+\):\n}
    expect(out).to match(/#{heading}(  - pid \d+  pi \/ dies \/ c\n)?\z/), output_report
    expect(reports('reviews/*.md').size).to eq(1)
    expect(leftover_scratch_dirs).to be_empty
    expect_agents_terminated(1)
  end

  %w[TERM HUP QUIT].each do |signal|
    it "treats SIG#{signal} sent to agent-council alone like Ctrl-C" do
      skip 'JRuby leaves QUIT to the JVM' if signal == 'QUIT' && RUBY_ENGINE == 'jruby'
      write_config(%w[dies dies])

      status = run_council(started: 2) { |pid| Process.kill(signal, pid) }

      expect_died_by(status, signal)
      expect_quiet_interrupt
      expect(leftover_scratch_dirs).to be_empty
      expect_agents_terminated(2)
    end
  end

  # A closing terminal can deliver two SIGHUPs at once (one forwarded by the
  # shell, one from the kernel). Sent back to back here they'd merge into
  # one pending signal, so the second follows once the first is handled.
  it 'does not let a repeated SIGHUP skip the graceful stop' do
    write_config(%w[dies dies])

    status = run_council(started: 2) do |pid|
      Process.kill('HUP', pid)
      wait_until(5, 'the first SIGHUP to be handled') { err.include?('Interrupted.') }
      Process.kill('HUP', pid)
    end

    expect_died_by(status, 'HUP')
    expect_quiet_interrupt
    expect(leftover_scratch_dirs).to be_empty
    expect_agents_terminated(2)
  end

  it 'keeps running on SIGHUP when started ignoring it, as under nohup' do
    write_config(%w[dies])

    status = run_council(started: 1, ignoring_hup: true) do |pid|
      Process.kill('HUP', pid)
      sleep 0.5
      expect(Process.wait2(pid, Process::WNOHANG)).to be_nil, output_report
      Process.kill('INT', pid)
    end

    expect_died_by(status, 'INT')
    expect_agents_terminated(1)
  end

  it 'keeps running on SIGQUIT under JRuby, whose JVM takes it' do
    skip 'JRuby only' unless RUBY_ENGINE == 'jruby'
    write_config(%w[dies])

    status = run_council(started: 1) do |pid|
      Process.kill('QUIT', pid)
      sleep 0.5
      expect(Process.wait2(pid, Process::WNOHANG)).to be_nil, output_report
      Process.kill('INT', pid)
    end

    expect_died_by(status, 'INT')
    expect_agents_terminated(1)
  end

  it 'kills agents and exits at once on a second Ctrl-C while agents survive SIGTERM' do
    write_config(%w[deaf deaf])

    second_at = nil
    status = run_council(started: 2) do |pid|
      Process.kill('INT', -pid)
      wait_until(5, 'the agents to get SIGTERM') { Dir.children(termed_dir).size == 2 }
      second_at = monotonic_now
      Process.kill('INT', -pid)
    end

    expect_died_by(status, 'INT')
    expect(exited_at.first - second_at).to be < 2 # not waiting out the grace period
    expect_quiet_interrupt
    expect_agents_terminated(2)
  end
end
