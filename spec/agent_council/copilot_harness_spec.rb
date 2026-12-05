# frozen_string_literal: true

# Tests for lib/agent_council/harnesses/copilot_harness.rb (no model calls).
# Fixtures in spec/fixtures/copilot/ are sanitized JSONL streams captured from
# `copilot --output-format json` (GitHub Copilot CLI 1.0.67).
# Run with: rspec
require 'spec_helper'
require 'json'

RSpec.describe AgentCouncil::Harnesses::CopilotHarness do
  def fixture(name)
    harness_fixture('copilot', name)
  end

  def assistant_event(content, phase: 'final_answer', output_tokens: 10)
    { 'type' => 'assistant.message',
      'data' => { 'messageId' => 'm1', 'content' => content, 'phase' => phase,
                  'outputTokens' => output_tokens } }
  end

  def result_event(exit_code: 0)
    { 'type' => 'result', 'sessionId' => 's1', 'exitCode' => exit_code,
      'usage' => { 'premiumRequests' => 1 } }
  end

  describe '.argv' do
    it 'invokes copilot in JSONL mode with shell allowed, write denied, and no provider flag' do
      argv = described_class.argv('github-copilot', 'gpt-5.3-codex')
      expect(argv.first).to eq('copilot')
      expect(argv).to include('--no-auto-update', '--no-color', '--no-ask-user',
        '--no-remote-export', '--allow-tool=shell', '--deny-tool=write')
      expect(argv.each_cons(2)).to include(%w[--output-format json], %w[--model gpt-5.3-codex])
      expect(argv).not_to include('-p', '--prompt', '--allow-all', '--allow-all-tools', '--yolo')
      expect(argv).not_to include('github-copilot')
    end

    it 'reads back --model via inherited model_label' do
      argv = described_class.argv('github-copilot', 'claude-sonnet-4.6')
      expect(described_class.model_label(argv)).to eq('claude-sonnet-4.6')
    end
  end

  describe '.env' do
    it 'uses the default empty env' do
      expect(described_class.env('/scratch')).to eq({})
    end
  end

  describe '.stdin_data' do
    it 'prepends the shared read-only scaffolding to the prompt' do
      data = described_class.stdin_data('Review this repo.')
      expect(data).to eq("#{AgentCouncil::Harnesses.scaffold_text}\n\nReview this repo.")
    end
  end

  describe '.assistant_messages' do
    it 'returns assistant.message data hashes in order' do
      messages = described_class.assistant_messages(fixture('success'))
      expect(messages.size).to eq(2)
      expect(messages.map { |m| m['phase'] }).to eq(%w[commentary final_answer])
    end

    it 'skips malformed JSON lines and non-hash data' do
      jsonl = "not json\n#{JSON.generate({ 'type' => 'assistant.message', 'data' => 'bad' })}\n" \
              "#{JSON.generate(assistant_event('ok'))}\n"
      expect(described_class.assistant_messages(jsonl).map { |m| m['content'] }).to eq(['ok'])
    end
  end

  describe '.final_response' do
    it 'returns the last assistant.message with nonblank text on a successful run' do
      expect(described_class.final_response(fixture('success')))
        .to eq('The first line is `# frozen_string_literal: true`.')
    end

    it 'returns the final answer when a tool call was denied but the run succeeded' do
      expect(described_class.final_response(fixture('denied')))
        .to eq('The file creation was denied by the write rule.')
    end

    it 'returns nil when the stream has no result event' do
      jsonl = jsonl_stream(assistant_event('partial'))
      expect(described_class.final_response(jsonl)).to be_nil
    end

    it 'returns nil when result has a non-zero exitCode' do
      jsonl = jsonl_stream(assistant_event('partial'), result_event(exit_code: 1))
      expect(described_class.final_response(jsonl)).to be_nil
    end

    it 'returns nil when a session.error followed the last assistant.message' do
      jsonl = jsonl_stream(
        assistant_event('partial'),
        { 'type' => 'session.error', 'data' => { 'message' => 'rate limited' } },
        result_event(exit_code: 0)
      )
      expect(described_class.final_response(jsonl)).to be_nil
    end

    it 'returns nil when a blank assistant.message follows a session.error' do
      jsonl = jsonl_stream(
        assistant_event('narration', phase: 'commentary'),
        { 'type' => 'session.error', 'data' => { 'message' => 'rate limited' } },
        assistant_event("  \n"),
        result_event(exit_code: 0)
      )
      expect(described_class.final_response(jsonl)).to be_nil
    end

    it 'does not save commentary narration when the final answer is blank' do
      jsonl = jsonl_stream(
        assistant_event('Checking files...', phase: 'commentary'),
        assistant_event("  \n", phase: 'final_answer'),
        result_event(exit_code: 0)
      )
      expect(described_class.final_response(jsonl)).to be_nil
    end

    it 'does not save tool-call narration (non-empty toolRequests) even without a phase' do
      narration = { 'type' => 'assistant.message',
                    'data' => { 'messageId' => 'm1', 'content' => 'Let me inspect Gemfile.',
                                'toolRequests' => [{ 'name' => 'view' }] } }
      jsonl = jsonl_stream(narration, assistant_event("  \n"), result_event(exit_code: 0))
      expect(described_class.final_response(jsonl)).to be_nil
    end

    it 'ignores subagent assistant.message and session.error events carrying agentId' do
      sub_msg = assistant_event('subagent reply').merge('agentId' => 'sub-1')
      sub_err = { 'type' => 'session.error', 'agentId' => 'sub-1', 'data' => { 'message' => 'sub boom' } }
      jsonl = jsonl_stream(assistant_event('parent answer'), sub_msg, sub_err, result_event(exit_code: 0))
      expect(described_class.final_response(jsonl)).to eq('parent answer')
      expect(described_class.error_message(jsonl)).to be_nil
    end

    it 'returns the response when an earlier session.error was followed by an assistant.message' do
      jsonl = jsonl_stream(
        { 'type' => 'session.error', 'data' => { 'message' => 'transient glitch' } },
        assistant_event('recovered answer'),
        result_event(exit_code: 0)
      )
      expect(described_class.final_response(jsonl)).to eq('recovered answer')
    end

    it 'skips trailing blank assistant messages' do
      jsonl = jsonl_stream(assistant_event('actual answer'), assistant_event("  \n"), result_event)
      expect(described_class.final_response(jsonl)).to eq('actual answer')
    end
  end

  describe '.usage' do
    it 'returns nil because Copilot JSONL omits input/cache tokens and USD cost' do
      expect(described_class.usage(fixture('success'))).to be_nil
      expect(described_class.usage('')).to be_nil
    end
  end

  describe '.error_message' do
    it 'returns nil for a successful run with final text' do
      expect(described_class.error_message(fixture('success'))).to be_nil
      expect(described_class.error_message(fixture('denied'))).to be_nil
    end

    it 'reports a session.error message from the error fixture' do
      expect(described_class.error_message(fixture('error')))
        .to eq('Not authenticated. Run `copilot login`.')
    end

    it 'reports a missing result event' do
      expect(described_class.error_message(jsonl_stream(assistant_event('partial'))))
        .to eq('the stream has no result event')
    end

    it 'prefers session.error when the stream has no result event' do
      jsonl = jsonl_stream({ 'type' => 'session.error', 'data' => { 'message' => 'connection reset' } })
      expect(described_class.error_message(jsonl)).to eq('connection reset')
    end

    it 'reports non-zero result exitCode when no session.error is present' do
      jsonl = jsonl_stream(result_event(exit_code: 2))
      expect(described_class.error_message(jsonl)).to eq('copilot reported exitCode 2')
    end

    it 'reports a terminal session.error even when result exitCode is 0' do
      jsonl = jsonl_stream(
        assistant_event('partial'),
        { 'type' => 'session.error', 'data' => { 'message' => 'quota exceeded' } },
        result_event(exit_code: 0)
      )
      expect(described_class.error_message(jsonl)).to eq('quota exceeded')
    end

    it 'reports a session.error even when followed by a blank assistant.message' do
      jsonl = jsonl_stream(
        { 'type' => 'session.error', 'data' => { 'message' => 'quota exceeded' } },
        assistant_event("  \n"),
        result_event(exit_code: 0)
      )
      expect(described_class.error_message(jsonl)).to eq('quota exceeded')
    end

    it 'reports when the session succeeded with only commentary and no final message text' do
      jsonl = jsonl_stream(
        assistant_event('Checking files...', phase: 'commentary'),
        assistant_event("  \n"),
        result_event
      )
      expect(described_class.error_message(jsonl)).to eq('the agent gave no final message')
    end

    it 'does not report a stale recovered session.error on missing result or nonzero exitCode' do
      recovered_no_result = jsonl_stream(
        { 'type' => 'session.error', 'data' => { 'message' => 'old glitch' } },
        assistant_event('recovered answer')
      )
      expect(described_class.error_message(recovered_no_result)).to eq('the stream has no result event')

      recovered_nonzero = jsonl_stream(
        { 'type' => 'session.error', 'data' => { 'message' => 'old glitch' } },
        assistant_event('recovered answer'),
        result_event(exit_code: 1)
      )
      expect(described_class.error_message(recovered_nonzero)).to eq('copilot reported exitCode 1')
      expect(described_class.exit_detail(recovered_nonzero, '')).to eq('copilot reported exitCode 1')
    end

    it 'gives a fallback reason when session.error has no message' do
      jsonl = jsonl_stream({ 'type' => 'session.error', 'data' => {} }, result_event(exit_code: 1))
      expect(described_class.error_message(jsonl)).to eq('the session failed and gave no reason')
    end
  end

  describe '.exit_detail' do
    it 'prefers a session.error message from stdout' do
      expect(described_class.exit_detail(fixture('error'), 'stderr noise'))
        .to eq('Not authenticated. Run `copilot login`.')
    end

    it 'falls back to stderr first nonblank line' do
      expect(described_class.exit_detail('', "\n  Error: Model \"x\" is not available.\nmore"))
        .to eq('Error: Model "x" is not available.')
    end

    it 'finds a plain Error: line on stdout when stderr is empty' do
      stdout = "#{JSON.generate({ 'type' => 'session.mcp_server_status_changed', 'data' => {} })}\n" \
               "Error: Model \"gpt-4.1\" from --model flag is not available.\n"
      expect(described_class.exit_detail(stdout, ''))
        .to eq('Error: Model "gpt-4.1" from --model flag is not available.')
    end

    it 'falls back to stderr when a session.error has no message or was recovered before a crash' do
      messageless = jsonl_stream({ 'type' => 'session.error', 'data' => {} })
      expect(described_class.exit_detail(messageless, "fatal crash\n")).to eq('fatal crash')

      recovered = jsonl_stream(
        { 'type' => 'session.error', 'data' => { 'message' => 'old glitch' } },
        assistant_event('recovered')
      )
      expect(described_class.exit_detail(recovered, "later crash\n")).to eq('later crash')
    end

    it 'falls back to result-level error_message when stderr and Error: line are absent' do
      expect(described_class.exit_detail(jsonl_stream(result_event(exit_code: 1)), ''))
        .to eq('copilot reported exitCode 1')
    end

    it 'returns NO_ERROR_OUTPUT when neither stdout nor stderr explains the failure' do
      expect(described_class.exit_detail('', " \n")).to eq(AgentCouncil::Harnesses::Harness::NO_ERROR_OUTPUT)
    end
  end

  describe '.warnings' do
    it 'returns empty array when no tool calls were denied' do
      expect(described_class.warnings(fixture('success'))).to eq([])
    end

    it 'reports a denied tool call from the denied fixture' do
      expect(described_class.warnings(fixture('denied')))
        .to eq(['Copilot refused 1 tool call: apply_patch'])
    end

    it 'deduplicates tool names and caps the list at MAX_LISTED_TOOLS' do
      events = (1..7).flat_map do |i|
        name = i <= 2 ? 'apply_patch' : "tool_#{i}"
        [
          { 'type' => 'tool.execution_start', 'data' => { 'toolCallId' => "c#{i}", 'toolName' => name } },
          { 'type' => 'tool.execution_complete',
            'data' => { 'toolCallId' => "c#{i}", 'success' => false,
                        'error' => { 'code' => 'denied', 'message' => 'denied' } } },
        ]
      end
      expect(described_class.warnings(jsonl_stream(*events)))
        .to eq(['Copilot refused 7 tool calls: apply_patch; tool_3; tool_4; tool_5; tool_6; and 1 more'])
    end

    it 'includes a refused call target from arguments and truncates long targets' do
      long_cmd = "git log #{'--oneline ' * 15}".strip
      jsonl = jsonl_stream(
        { 'type' => 'tool.execution_start',
          'data' => { 'toolCallId' => 'c1', 'toolName' => 'bash',
                      'arguments' => { 'command' => "git status\n--short" } } },
        { 'type' => 'tool.execution_complete',
          'data' => { 'toolCallId' => 'c1', 'success' => false,
                      'error' => { 'code' => 'denied', 'message' => 'denied' } } },
        { 'type' => 'tool.execution_start',
          'data' => { 'toolCallId' => 'c2', 'toolName' => 'bash',
                      'arguments' => { 'command' => long_cmd } } },
        { 'type' => 'tool.execution_complete',
          'data' => { 'toolCallId' => 'c2', 'success' => false,
                      'error' => { 'code' => 'denied', 'message' => 'denied' } } }
      )
      expect(described_class.warnings(jsonl)).to eq([
        "Copilot refused 2 tool calls: bash (git status --short); bash (#{long_cmd[0, 80]}...)",
      ])
    end

    it 'skips blank earlier TARGET_KEYS when selecting a refused call target' do
      jsonl = jsonl_stream(
        { 'type' => 'tool.execution_start',
          'data' => { 'toolCallId' => 'c1', 'toolName' => 'view',
                      'arguments' => { 'command' => '  ', 'path' => '/etc/hosts' } } },
        { 'type' => 'tool.execution_complete',
          'data' => { 'toolCallId' => 'c1', 'success' => false,
                      'error' => { 'code' => 'denied', 'message' => 'denied' } } }
      )
      expect(described_class.warnings(jsonl)).to eq(['Copilot refused 1 tool call: view (/etc/hosts)'])
    end

    it 'falls back to unknown tool when tool.execution_start is missing' do
      jsonl = jsonl_stream(
        { 'type' => 'tool.execution_complete',
          'data' => { 'toolCallId' => 'missing', 'success' => false,
                      'error' => { 'code' => 'denied', 'message' => 'denied' } } }
      )
      expect(described_class.warnings(jsonl)).to eq(['Copilot refused 1 tool call: unknown tool'])
    end

    it 'ignores non-denied tool failures' do
      jsonl = jsonl_stream(
        { 'type' => 'tool.execution_start', 'data' => { 'toolCallId' => 'c1', 'toolName' => 'bash' } },
        { 'type' => 'tool.execution_complete',
          'data' => { 'toolCallId' => 'c1', 'success' => false,
                      'error' => { 'code' => 'execution_error', 'message' => 'exit 1' } } }
      )
      expect(described_class.warnings(jsonl)).to eq([])
    end
  end
end
