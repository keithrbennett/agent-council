# frozen_string_literal: true

# Tests for lib/agent_council/harnesses/muse_harness.rb (no model calls).
# Fixtures under spec/fixtures/muse/ were captured from Muse Code 1.4.28
# against a local mock OpenAI Responses endpoint and sanitized, except
# environment_failure.jsonl: the proposal and failure records of a shell
# call from a live run whose sandbox (bubblewrap) failed to start, with
# IDs and timestamps replaced.
# Run with: rspec
require 'spec_helper'
require 'tmpdir'

RSpec.describe AgentCouncil::Harnesses::MuseHarness do
  let(:fixtures) { File.expand_path('../fixtures/muse', __dir__) }

  def fixture(name)
    File.read(File.join(fixtures, "#{name}.jsonl"))
  end

  def jsonl(*events)
    "#{events.map { |event| JSON.generate(event) }.join("\n")}\n"
  end

  def delta(text)
    { 'payload_type' => 'run.output.delta', 'payload' => { 'kind' => 'run_output_delta', 'text' => text } }
  end

  def tool_result(text = 'ok')
    { 'payload_type' => 'tool.result', 'payload' => { 'kind' => 'tool_result', 'text' => text } }
  end

  def terminal(status = 'completed', text: '', reason: nil)
    { 'payload_type' => "run.terminal.#{status}",
      'payload'      => { 'kind' => 'run_terminal', 'terminal' => status, 'text' => text,
                          'reason' => reason } }
  end

  def usage_event(models)
    { 'payload_type' => 'run.usage', 'payload' => { 'kind' => 'run_usage', 'models' => models } }
  end

  # event with its payload tagged as belonging to the run with ID run_id.
  def in_run(run_id, event)
    event.merge('payload' => event['payload'].merge('run_stream' => { 'id' => run_id, 'kind' => 'run' }))
  end

  def refused(task_id, tool, reason: 'needs approval')
    [
      { 'payload_type' => 'task.lifecycle.proposed',
        'payload'      => { 'event' => { 'task_id' => task_id, 'task_kind' => "tool.#{tool}" } } },
      { 'payload_type' => 'task.lifecycle.rejected',
        'payload'      => { 'event' => { 'task_id' => task_id, 'reason' => reason } } },
    ]
  end

  describe '.argv' do
    it 'invokes muse exec with JSONL output, no session log, headless flags, and --model' do
      argv = described_class.argv('meta', 'muse-spark-1.3')
      expect(argv).to eq([
        'muse', 'exec',
        '--json',
        '--no-session-log',
        '--disable-request-user-input',
        '--disable-reminders',
        '--model', 'muse-spark-1.3'
      ])
    end

    it 'does not pass write-disable, trust, approval/sandbox bypass, or provider flags' do
      argv = described_class.argv('meta', 'muse-spark-1.3')
      expect(argv).not_to include('--disable-write', '--trust-workspace', '--disable-approval',
        '--disable-sandbox', '--yolo', '--provider')
    end
  end

  describe '.env' do
    it 'turns off the launcher\'s background self-update' do
      expect(described_class.env('/scratch')).to eq('MUSE_NO_AUTO_UPDATE' => '1')
    end
  end

  describe '.prompt_argv and .stdin_data' do
    it 'writes scaffold + prompt to scratch_dir and passes --prompt-file' do
      Dir.mktmpdir do |dir|
        extra = described_class.prompt_argv(dir, 'Analyze this repo.')
        expect(extra.size).to eq(2)
        expect(extra.first).to eq('--prompt-file')
        path = extra.last
        expect(File.dirname(path)).to eq(dir)
        content = File.read(path, encoding: Encoding::UTF_8)
        expect(content).to start_with(AgentCouncil::Harnesses.scaffold_text)
        expect(content).to end_with("\n\nAnalyze this repo.")
      end
    end

    it 'preserves binary-tagged valid UTF-8 and scrubs invalid UTF-8 bytes when writing the prompt file' do
      Dir.mktmpdir do |dir|
        binary_utf8 = "caf\u00e9 \u2014 na\u00efve".b
        extra = described_class.prompt_argv(dir, binary_utf8)
        expect(File.read(extra.last, encoding: Encoding::UTF_8)).to end_with("\n\ncafé — naïve")

        bad = "hello \xFF world".dup.force_encoding(Encoding::UTF_8)
        extra = described_class.prompt_argv(dir, bad)
        content = File.read(extra.last, encoding: Encoding::UTF_8)
        expect(content).to be_valid_encoding
        expect(content).to include('hello ')
      end
    end

    it 'returns empty stdin_data since muse exec reserves stdin for --api-key-stdin' do
      expect(described_class.stdin_data('Analyze this repo.')).to eq('')
    end
  end

  describe '.model_label' do
    it 'reads --model from argv' do
      expect(described_class.model_label(described_class.argv('meta', 'muse-spark-1.3')))
        .to eq('muse-spark-1.3')
    end
  end

  describe '.final_response' do
    it 'reads the final response from a completed single-turn stream' do
      expect(described_class.final_response(fixture(:success))).to eq('2 + 2 = 4.')
    end

    it 'excludes pre-tool narration and joins post-tool deltas instead of using concatenated terminal text' do
      expect(described_class.final_response(fixture(:denied))).to eq('Final report after refusal.')
    end

    it 'joins multiple run.output.delta events in the final turn' do
      stream = jsonl(
        delta('Narration'),
        tool_result('done'),
        delta('Part 1. '),
        delta('Part 2.'),
        terminal('completed', text: 'NarrationPart 1. Part 2.')
      )
      expect(described_class.final_response(stream)).to eq('Part 1. Part 2.')
    end

    it 'returns nil when the final turn after a tool call emitted no text' do
      stream = jsonl(
        delta('Pre-tool narration'),
        tool_result('done'),
        terminal('completed', text: 'Pre-tool narration')
      )
      expect(described_class.final_response(stream)).to be_nil
    end

    it 'falls back to terminal text when no run.output.delta event has non-whitespace text' do
      expect(described_class.final_response(jsonl(terminal('completed', text: 'Direct terminal reply.'))))
        .to eq('Direct terminal reply.')
      empty_delta_stream = jsonl(delta(''), terminal('completed', text: 'Fallback after empty delta.'))
      expect(described_class.final_response(empty_delta_stream)).to eq('Fallback after empty delta.')

      blank_delta_stream = jsonl(delta("  \n"), terminal('completed', text: 'Fallback after blank delta.'))
      expect(described_class.final_response(blank_delta_stream)).to eq('Fallback after blank delta.')
    end

    it 'ignores malformed records whose payload or nested event is not a Hash' do
      stream = jsonl(
        { 'payload_type' => 'run.output.delta', 'payload' => [] },
        { 'payload_type' => 'task.lifecycle.proposed', 'payload' => 'oops' },
        { 'payload_type' => 'task.lifecycle.rejected', 'payload' => { 'event' => ['bad'] } },
        delta('Clean reply.'),
        terminal('completed', text: 'Clean reply.')
      )
      expect(described_class.final_response(stream)).to eq('Clean reply.')
      expect(described_class.assistant_messages(stream)).to eq([{ 'text' => 'Clean reply.' }])
      expect(described_class.warnings(stream)).to eq([])
    end

    it 'treats a task.lifecycle.proposed tool event as a boundary even without a tool.result' do
      stream = jsonl(
        delta('Pre-tool narration'),
        { 'payload_type' => 'task.lifecycle.proposed',
          'payload'      => { 'event' => { 'kind' => 'proposed', 'task_id' => 't1',
                                           'task_kind' => 'tool.bash' } } },
        { 'payload_type' => 'task.lifecycle.rejected',
          'payload'      => { 'event' => { 'kind' => 'rejected', 'task_id' => 't1',
                                           'reason' => 'needs approval' } } },
        delta('Final answer.'),
        terminal('completed', text: 'Pre-tool narrationFinal answer.')
      )
      expect(described_class.final_response(stream)).to eq('Final answer.')
      expect(described_class.assistant_messages(stream)).to eq([
        { 'text' => 'Pre-tool narration' },
        { 'text' => 'Final answer.' },
      ])
    end

    it 'ignores child-run deltas and tool boundaries from a different run_stream id' do
      parent = { 'id' => 'run-parent', 'kind' => 'run' }
      child = { 'id' => 'run-child', 'kind' => 'run' }
      stream = jsonl(
        { 'payload_type' => 'run.output.delta',
          'payload'      => { 'kind' => 'run_output_delta', 'run_stream' => parent,
                              'text' => 'Parent report.' } },
        { 'payload_type' => 'tool.result',
          'payload'      => { 'kind' => 'tool_result', 'run_stream' => child, 'text' => 'child tool' } },
        { 'payload_type' => 'run.output.delta',
          'payload'      => { 'kind' => 'run_output_delta', 'run_stream' => child,
                              'text' => 'Child chatter.' } },
        { 'payload_type' => 'run.terminal.completed',
          'payload'      => { 'kind' => 'run_terminal', 'run_stream' => parent, 'terminal' => 'completed',
                              'text' => 'Parent report.', 'reason' => nil } }
      )
      expect(described_class.final_response(stream)).to eq('Parent report.')
      expect(described_class.assistant_messages(stream)).to eq([{ 'text' => 'Parent report.' }])
    end

    it "takes the top-level run's terminal record, not a child's that comes after it" do
      stream = jsonl(
        in_run('run-parent', delta('Parent report.')),
        in_run('run-parent', terminal('completed', text: 'Parent report.')),
        in_run('run-child', delta('Child chatter.')),
        in_run('run-child', terminal('failed', reason: 'child failed'))
      )
      expect(described_class.final_response(stream)).to eq('Parent report.')
      expect(described_class.error_message(stream)).to be_nil
    end

    it 'returns nil for a failed or incomplete stream' do
      expect(described_class.final_response(fixture(:error))).to be_nil
      expect(described_class.final_response(jsonl(delta('partial')))).to be_nil
    end
  end

  describe '.assistant_messages' do
    it 'groups run.output.delta events by turn across tool boundaries' do
      expect(described_class.assistant_messages(fixture(:success))).to eq([{ 'text' => '2 + 2 = 4.' }])
      expect(described_class.assistant_messages(fixture(:denied))).to eq([
        { 'text' => 'Checking the repository first.' },
        { 'text' => 'Final report after refusal.' },
      ])
    end

    it 'returns empty array when no deltas were emitted' do
      expect(described_class.assistant_messages(fixture(:error))).to eq([])
    end
  end

  describe '.usage' do
    it 'subtracts cached_tokens from input_tokens and keeps output_tokens (which includes reasoning)' do
      expect(described_class.usage(fixture(:success))).to eq(
        'input' => 1100, 'output' => 120, 'cache_read' => 400, 'cache_write' => 0
      )
      expect(described_class.usage(fixture(:denied))).to eq(
        'input' => 1200, 'output' => 90, 'cache_read' => 1000, 'cache_write' => 0
      )
    end

    it 'sums usage across multiple model entries and clamps negative uncached input to 0' do
      stream = jsonl(
        usage_event([
          { 'input_tokens' => 500, 'cached_tokens' => 600, 'output_tokens' => 50, 'reasoning_tokens' => 10 },
          { 'input_tokens' => 1000, 'cached_tokens' => 200, 'output_tokens' => 75, 'reasoning_tokens' => 5 },
        ])
      )
      expect(described_class.usage(stream)).to eq(
        'input' => 800, 'output' => 125, 'cache_read' => 800, 'cache_write' => 0
      )
    end

    it "reads the top-level run's run.usage record, not a child's that comes after it" do
      stream = jsonl(
        in_run('run-parent', delta('Parent report.')),
        in_run('run-parent', usage_event([{ 'input_tokens' => 1000, 'output_tokens' => 100 }])),
        in_run('run-child', usage_event([{ 'input_tokens' => 7, 'output_tokens' => 3 }])),
        in_run('run-parent', terminal('completed', text: 'Parent report.'))
      )
      expect(described_class.usage(stream)).to eq(
        'input' => 1000, 'output' => 100, 'cache_read' => 0, 'cache_write' => 0
      )
    end

    it 'returns nil when models is empty, all counts are zero, or run.usage is absent' do
      expect(described_class.usage(fixture(:error))).to be_nil
      zero_usage = jsonl(usage_event([{ 'input_tokens' => 0, 'output_tokens' => 0 }]))
      expect(described_class.usage(zero_usage)).to be_nil
      expect(described_class.usage('')).to be_nil
    end
  end

  describe '.error_message' do
    it 'returns nil for a completed stream with a final response' do
      expect(described_class.error_message(fixture(:success))).to be_nil
      expect(described_class.error_message(fixture(:denied))).to be_nil
    end

    it 'returns the terminal failure reason for a failed stream' do
      expect(described_class.error_message(fixture(:error)))
        .to eq('API error 400: Simulated API failure (invalid_request_error)')
    end

    it 'handles cancelled and reasonless terminal events' do
      expect(described_class.error_message(jsonl(terminal('cancelled', reason: 'user aborted'))))
        .to eq('user aborted')
      expect(described_class.error_message(jsonl(terminal('cancelled'))))
        .to eq('the run ended with status cancelled and gave no reason')
      expect(described_class.error_message(jsonl(terminal('failed'))))
        .to eq('the agent failed and gave no reason')
    end

    it 'reports missing terminal event or missing final message' do
      expect(described_class.error_message('')).to eq('the stream has no run.terminal event')
      expect(described_class.error_message(jsonl(terminal('completed', text: '   '))))
        .to eq('the agent gave no final message')
    end
  end

  describe '.exit_detail' do
    it 'prefers a non-completed terminal event reason from stdout' do
      stderr = "muse: local session messaging disabled: session logging is required\nrun ended with Failed\n"
      expect(described_class.exit_detail(fixture(:error), stderr))
        .to eq('API error 400: Simulated API failure (invalid_request_error)')
    end

    it 'skips noisy startup lines on stderr to surface the actual error' do
      stderr = <<~ERR
        muse: login did not complete: login failed: device flow transport error
        muse: local session messaging disabled: session logging is required
        tbh: failed to write model catalog cache: Read-only file system (os error 30)
        missing meta credentials: run `muse login` or set META_API_KEY
      ERR
      expect(described_class.exit_detail('', stderr))
        .to eq('missing meta credentials: run `muse login` or set META_API_KEY')
    end

    it 'surfaces substantive muse: error lines such as bad -c flags' do
      stderr = "muse: -c unknown_key: refusing run: unknown key\nusage: muse exec [OPTIONS]\n"
      expect(described_class.exit_detail('', stderr))
        .to eq('muse: -c unknown_key: refusing run: unknown key')
    end

    it 'skips trusted-workspace and warning startup notices on stderr to surface the actual error' do
      stderr = <<~ERR
        muse: local session messaging disabled: session logging is required
        muse: workspace root: /repo (cwd default)
        muse: workspace trust: trusted source=user-config
        muse: warning: rules file at /repo/CLAUDE.md is ignored this session
        muse: warning: project MCP servers from .mcp.json, if any, are not loaded because the workspace is untrusted
        missing meta credentials: run `muse login` or set META_API_KEY
      ERR
      expect(described_class.exit_detail('', stderr))
        .to eq('missing meta credentials: run `muse login` or set META_API_KEY')
    end

    it 'surfaces a lone login failure stderr line when no primary error line exists' do
      stderr = <<~ERR
        muse: local session messaging disabled: session logging is required
        muse: login did not complete: login failed: device flow transport error
      ERR
      expect(described_class.exit_detail('', stderr))
        .to eq('muse: login did not complete: login failed: device flow transport error')
    end

    it 'falls back to terminal error_message or NO_ERROR_OUTPUT for notices/warnings-only stderr' do
      noisy_only = <<~ERR
        muse: local session messaging disabled: session logging is required
        muse: workspace trust: trusted source=run-flag
        muse: warning: project MCP servers from .mcp.json, if any, are not loaded because the workspace is untrusted
      ERR
      expect(described_class.exit_detail('', noisy_only))
        .to eq(AgentCouncil::Harnesses::Harness::NO_ERROR_OUTPUT)
      expect(described_class.exit_detail(jsonl(terminal('failed')), noisy_only))
        .to eq('the agent failed and gave no reason')
      expect(described_class.exit_detail('', '')).to eq(AgentCouncil::Harnesses::Harness::NO_ERROR_OUTPUT)
    end

    it 'names the signal from the line muse prints when signaled (it then exits 143, not by the signal)' do
      stopped = <<~ERR
        muse: workspace root: /repo (cwd default)
        received SIGTERM; flushed session logs
      ERR
      expect(described_class.exit_detail('', stopped)).to eq('stopped by SIGTERM')
      expect(described_class.exit_detail('', "received SIGRTMIN+1; flushed session logs\n"))
        .to eq('stopped by SIGRTMIN+1')
    end

    it 'prefers a primary stderr line to the signal' do
      stderr = "error: something broke\nreceived SIGTERM; flushed session logs\n"
      expect(described_class.exit_detail('', stderr)).to eq('error: something broke')
    end
  end

  describe '.warnings' do
    it 'returns empty array when no tool call was refused or hit a broken environment' do
      expect(described_class.warnings(fixture(:success))).to eq([])
      expect(described_class.warnings(fixture(:error))).to eq([])
    end

    it 'reports tool calls that failed with an environment failure, with the reason' do
      expect(described_class.warnings(fixture(:environment_failure)))
        .to eq(['Muse could not run 1 tool call: bash (environment failure: bubblewrap setup failed ' \
                'before command execution: bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted)'])
    end

    describe 'environment failures' do
      let(:broken) do
        "environment failure: sandbox broke\n\nThe execution environment is broken: do not retry."
      end

      def failed(task_id, reason)
        { 'payload_type' => 'task.lifecycle.failed',
          'payload'      => { 'event' => { 'task_id' => task_id, 'reason' => reason } } }
      end

      def proposed(task_id, task_kind)
        { 'payload_type' => 'task.lifecycle.proposed',
          'payload'      => { 'event' => { 'task_id' => task_id, 'task_kind' => task_kind } } }
      end

      it 'lists refusals and environment failures apart, ignoring other tool failures' do
        proposal, rejection = refused('t1', 'bash')
        events = [
          proposal, rejection,
          proposed('t2', 'tool.bash'), failed('t2', broken),
          proposed('t3', 'tool.bash'), failed('t3', broken),
          proposed('t4', 'tool.read_file'), failed('t4', 'No such file or directory'),
          proposed('t5', 'tool.bash'), failed('t5', 'environment failure: terminal process running')
        ]
        expect(described_class.warnings(jsonl(*events))).to eq([
          'Muse refused 1 tool call: bash (needs approval)',
          'Muse could not run 2 tool calls: bash (environment failure: sandbox broke)',
        ])
      end

      it 'ignores failures with no string reason, non-tool tasks, and unproposed tasks' do
        events = [
          proposed('t1', 'tool.bash'), failed('t1', nil),
          proposed('t2', 'model.meta.response'), failed('t2', broken),
          failed('t3', broken)
        ]
        expect(described_class.warnings(jsonl(*events))).to eq([])
      end

      it "includes child runs' environment failures" do
        events = [proposed('t1', 'tool.bash'), failed('t1', broken)]
          .map { |event| in_run('run-child', event) }
        parent = in_run('run-parent', { 'payload_type' => 'run.lifecycle.started', 'payload' => {} })
        expect(described_class.warnings(jsonl(parent, *events)))
          .to eq(['Muse could not run 1 tool call: bash (environment failure: sandbox broke)'])
      end

      it 'shortens a long reason' do
        first_line = "environment failure: #{'x' * 300}"
        reason = "#{first_line}\n\nThe execution environment is broken."
        warning = described_class.warnings(jsonl(proposed('t1', 'tool.bash'), failed('t1', reason))).first
        expect(warning).to eq("Muse could not run 1 tool call: bash (#{first_line[0, 200]}...)")
      end
    end

    it "reports refused tool calls from task.lifecycle.rejected events, with Muse's reason" do
      expect(described_class.warnings(fixture(:denied)))
        .to eq(['Muse refused 1 tool call: bash (this action needs approval, but no one is available to ' \
                'answer it in this headless run. To run it, allow it with a permission rule or profile, ' \
                'or use an interactive session.)'])
    end

    it 'names only the tool when a refusal has no usable reason' do
      [nil, '', " \n", ['bad']].each do |reason|
        expect(described_class.warnings(jsonl(*refused('t1', 'bash', reason: reason))))
          .to eq(['Muse refused 1 tool call: bash'])
      end
    end

    it "shows only the first line of a refusal's reason, shortened if long" do
      stream = jsonl(*refused('t1', 'bash', reason: "\n#{'x' * 300}\nMore detail."))
      expect(described_class.warnings(stream)).to eq(["Muse refused 1 tool call: bash (#{'x' * 200}...)"])
    end

    it "lists a tool's refusals once per distinct reason" do
      events = refused('t1', 'bash') + refused('t2', 'bash') + refused('t3', 'bash', reason: 'denied by rule')
      expect(described_class.warnings(jsonl(*events)))
        .to eq(['Muse refused 3 tool calls: bash (needs approval); bash (denied by rule)'])
    end

    it 'lists tools together when only later lines of their reasons differ' do
      events = refused('t1', 'bash', reason: "needs approval\nadvice A") +
        refused('t2', 'read_file', reason: "needs approval\nadvice B")
      expect(described_class.warnings(jsonl(*events)))
        .to eq(['Muse refused 2 tool calls: bash, read_file (needs approval)'])
    end

    it 'tells apart reasons that differ only past the shortened part' do
      events = %w[a b].flat_map { |suffix| refused(suffix, 'bash', reason: "#{'x' * 250}#{suffix}") }
      entry = "bash (#{'x' * 200}...)"
      expect(described_class.warnings(jsonl(*events)))
        .to eq(["Muse refused 2 tool calls: #{entry}; #{entry}"])
    end

    it 'lists tools refused with no reason apart from those refused with one' do
      events = refused('t1', 'bash', reason: nil) + refused('t2', 'bash') +
        refused('t3', 'read_file', reason: '')
      expect(described_class.warnings(jsonl(*events)))
        .to eq(['Muse refused 3 tool calls: bash, read_file; bash (needs approval)'])
    end

    it "includes child runs' refused tool calls" do
      parent = refused('t1', 'bash').map { |event| in_run('run-parent', event) }
      child = refused('t2', 'read_file').map { |event| in_run('run-child', event) }
      expect(described_class.warnings(jsonl(*parent, *child)))
        .to eq(['Muse refused 2 tool calls: bash, read_file (needs approval)'])
    end

    it 'matches a refusal to the proposal in the same run when runs reuse a task_id' do
      parent = refused('t1', 'bash').map { |event| in_run('run-parent', event) }
      child = refused('t1', 'read_file').map { |event| in_run('run-child', event) }
      parent_proposal, parent_rejection = parent
      events = [parent_proposal, *child, parent_rejection]
      expect(described_class.warnings(jsonl(*events)))
        .to eq(['Muse refused 2 tool calls: read_file, bash (needs approval)'])
    end

    it "treats a record naming no run as the top-level run's when matching a refusal" do
      proposal, rejection = refused('t1', 'bash')
      mixed_pairs = [[in_run('run-parent', proposal), rejection], [proposal, in_run('run-parent', rejection)]]
      mixed_pairs.each do |pair|
        expect(described_class.warnings(jsonl(*pair)))
          .to eq(['Muse refused 1 tool call: bash (needs approval)'])
      end
    end

    it 'lists a shared reason once, after its distinct tools, and ignores non-tool or unproposed tasks' do
      events = [
        { 'payload_type' => 'task.lifecycle.proposed',
          'payload'      => { 'event' => { 'task_id' => 'm1', 'task_kind' => 'model.meta.response' } } },
        { 'payload_type' => 'task.lifecycle.rejected',
          'payload'      => { 'event' => { 'task_id' => 'm1', 'reason' => 'not a tool' } } },
        { 'payload_type' => 'task.lifecycle.rejected',
          'payload'      => { 'event' => { 'task_id' => 'orphan', 'reason' => 'no proposed event' } } },
      ]
      %w[bash bash read_file web_fetch web_search monitor work_stop].each_with_index do |tool, i|
        id = "t#{i}"
        events << { 'payload_type' => 'task.lifecycle.proposed',
                    'payload'      => { 'event' => { 'task_id' => id, 'task_kind' => "tool.#{tool}" } } }
        events << { 'payload_type' => 'task.lifecycle.rejected',
                    'payload'      => { 'event' => { 'task_id' => id, 'reason' => 'needs approval' } } }
      end
      expect(described_class.warnings(jsonl(*events))).to eq([
        'Muse refused 7 tool calls: bash, read_file, web_fetch, web_search, monitor, work_stop ' \
        '(needs approval)',
      ])
    end

    it 'lists at most MAX_LISTED_CALLS reasons' do
      events = (1..6).flat_map { |i| refused("t#{i}", 'bash', reason: "reason #{i}") }
      expect(described_class.warnings(jsonl(*events))).to eq([
        'Muse refused 6 tool calls: bash (reason 1); bash (reason 2); bash (reason 3); ' \
        'bash (reason 4); bash (reason 5); and 1 more',
      ])
    end
  end
end
