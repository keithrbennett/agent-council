# frozen_string_literal: true

# Tests for lib/agent_council/harnesses/cursor_harness.rb (no model calls).
# Fixtures in spec/fixtures/cursor/: success.jsonl and denied.jsonl are
# sanitized JSONL streams captured from `agent -p --output-format stream-json --mode ask`
# (Cursor Agent CLI 2026.10.22-27dcf5f); error.jsonl is a synthetic fixture for
# defensive `is_error: true` handling (this CLI version reports errors on stderr
# with no `result` event).
# Run with: rspec
require 'spec_helper'
require 'json'

RSpec.describe AgentCouncil::Harnesses::CursorHarness do
  def fixture(name)
    harness_fixture('cursor', name)
  end

  def assistant_event(text)
    { 'type'    => 'assistant',
      'message' => { 'role' => 'assistant', 'content' => [{ 'type' => 'text', 'text' => text }] } }
  end

  def result_event(result: 'ok', is_error: false, usage: nil, errors: nil, error: nil)
    event = { 'type' => 'result', 'subtype' => is_error ? 'error' : 'success',
              'is_error' => is_error, 'result' => result }
    event['usage'] = usage if usage
    event['errors'] = errors if errors
    event['error'] = error if error
    event
  end

  def rejected_tool_event(key, args:, rejected: {})
    { 'type' => 'tool_call', 'subtype' => 'completed',
      'tool_call' => { key => { 'args' => args, 'result' => { 'rejected' => rejected } } } }
  end

  describe '.executable' do
    it 'uses the agent CLI binary while keeping NAME as cursor' do
      expect(described_class::NAME).to eq('cursor')
      expect(described_class.executable).to eq('agent')
    end
  end

  describe '.argv' do
    it 'invokes agent in stream-json print ask mode with no provider, trust, or force flags' do
      argv = described_class.argv('cursor', 'gpt-5.3-codex')
      expect(argv.first).to eq('agent')
      expect(argv).to include('-p')
      expect(argv.each_cons(2)).to include(%w[--output-format stream-json], %w[--mode ask],
        %w[--model gpt-5.3-codex])
      expect(argv).not_to include('--trust', '-f', '--force', '--yolo', '--approve-mcps',
        '--auto-review', '--sandbox', '--stream-partial-output', '--provider')
      expect(argv).not_to include('cursor')
    end

    it 'passes parameterized model strings verbatim' do
      model = 'claude-opus-4-8[context=1m,effort=high,fast=false]'
      argv = described_class.argv('cursor', model)
      expect(argv.each_cons(2)).to include(['--model', model])
    end

    it 'reads back --model via inherited model_label' do
      argv = described_class.argv('cursor', 'composer-2.5')
      expect(described_class.model_label(argv)).to eq('composer-2.5')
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
    it 'returns assistant message hashes in order' do
      messages = described_class.assistant_messages(fixture('denied'))
      expect(messages.size).to eq(2)
      expect(messages.map { |m| m['content'].first['text'] }).to eq([
        "I'll read `hello.txt` and run `pwd`.",
        'Read `hello.txt` (`hello`), but `pwd` was rejected.',
      ])
    end

    it 'skips malformed JSON lines and non-hash messages' do
      jsonl = "not json\n#{JSON.generate({ 'type' => 'assistant', 'message' => 'bad' })}\n" \
              "#{JSON.generate(assistant_event('ok'))}\n"
      expect(described_class.assistant_messages(jsonl).size).to eq(1)
    end
  end

  describe '.final_response' do
    it 'returns the assistant answer on a successful run' do
      expect(described_class.final_response(fixture('success')))
        .to eq('The first line is `# frozen_string_literal: true`.')
    end

    it 'returns only the post-tool assistant message, excluding pre-tool narration glued into result' do
      expect(described_class.final_response(fixture('denied')))
        .to eq('Read `hello.txt` (`hello`), but `pwd` was rejected.')
    end

    it 'joins multiple text content blocks in the final assistant message' do
      msg = {
        'type'    => 'assistant',
        'message' => {
          'role'    => 'assistant',
          'content' => [
            { 'type' => 'text', 'text' => 'Part 1. ' },
            { 'type' => 'other', 'text' => 'skip' },
            { 'type' => 'text', 'text' => 'Part 2.' },
          ],
        },
      }
      jsonl = jsonl_stream(msg, result_event(result: 'Part 1. Part 2.'))
      expect(described_class.final_response(jsonl)).to eq('Part 1. Part 2.')
    end

    it 'falls back to result text when the stream has no assistant events' do
      jsonl = jsonl_stream(result_event(result: 'Direct result.'))
      expect(described_class.final_response(jsonl)).to eq('Direct result.')
    end

    it 'does not salvage pre-tool narration when no assistant message follows the last tool call' do
      jsonl = jsonl_stream(
        assistant_event('Checking files...'),
        rejected_tool_event('shellToolCall', args: { 'command' => 'pwd' }),
        result_event(result: 'Checking files...')
      )
      expect(described_class.final_response(jsonl)).to be_nil
    end

    it 'returns nil when the stream has no result event' do
      expect(described_class.final_response(jsonl_stream(assistant_event('partial')))).to be_nil
    end

    it 'returns nil when result has is_error true' do
      expect(described_class.final_response(fixture('error'))).to be_nil
    end

    it 'joins multiple post-tool assistant events, e.g. split across a resumed retry' do
      jsonl = jsonl_stream(
        assistant_event('Checking...'),
        rejected_tool_event('shellToolCall', args: { 'command' => 'pwd' }),
        assistant_event('Part 1. '),
        { 'type' => 'retry', 'is_resume' => true },
        assistant_event('Part 2.'),
        result_event(result: 'Checking...Part 1. Part 2.')
      )
      expect(described_class.final_response(jsonl)).to eq('Part 1. Part 2.')
    end

    it 'resets the final response after a non-resumed retry event (is_resume false or omitted)' do
      jsonl = jsonl_stream(
        assistant_event('Aborted draft'),
        { 'type' => 'retry', 'is_resume' => false },
        assistant_event('Clean answer.'),
        result_event(result: 'Aborted draftClean answer.')
      )
      expect(described_class.final_response(jsonl)).to eq('Clean answer.')

      omitted = jsonl_stream(
        assistant_event('Aborted draft'),
        { 'type' => 'retry' },
        assistant_event('Clean answer.'),
        result_event(result: 'Aborted draftClean answer.')
      )
      expect(described_class.final_response(omitted)).to eq('Clean answer.')
    end

    it 'ignores a trailing empty assistant event after a text assistant event' do
      empty_assistant = { 'type' => 'assistant', 'message' => { 'role' => 'assistant', 'content' => [] } }
      jsonl = jsonl_stream(
        assistant_event('Real answer.'),
        empty_assistant,
        result_event(result: 'Real answer.')
      )
      expect(described_class.final_response(jsonl)).to eq('Real answer.')
    end

    it 'returns nil when the final assistant message is blank' do
      jsonl = jsonl_stream(assistant_event("  \n"), result_event(result: "  \n"))
      expect(described_class.final_response(jsonl)).to be_nil
    end
  end

  describe '.usage' do
    it 'extracts token counts from the result event with no cost' do
      expect(described_class.usage(fixture('success'))).to eq(
        'input' => 8221, 'output' => 201, 'cache_read' => 4224, 'cache_write' => 0
      )
    end

    it 'includes cacheWriteTokens when positive' do
      expect(described_class.usage(fixture('denied'))).to eq(
        'input' => 8810, 'output' => 755, 'cache_read' => 16_640, 'cache_write' => 120
      )
    end

    it 'returns nil when the stream has no result event or no usage' do
      expect(described_class.usage(jsonl_stream(assistant_event('hi')))).to be_nil
      expect(described_class.usage(fixture('error'))).to be_nil
    end

    it 'returns nil when all token counts are zero or non-positive' do
      jsonl = jsonl_stream(result_event(usage: { 'inputTokens' => 0, 'outputTokens' => -5,
                                                 'cacheReadTokens' => nil, 'cacheWriteTokens' => 'bad' }))
      expect(described_class.usage(jsonl)).to be_nil
    end
  end

  describe '.error_message' do
    it 'returns nil on a successful run' do
      expect(described_class.error_message(fixture('success'))).to be_nil
      expect(described_class.error_message(fixture('denied'))).to be_nil
    end

    it 'reports a missing result event' do
      expect(described_class.error_message(jsonl_stream(assistant_event('partial'))))
        .to eq('the stream has no result event')
    end

    it 'returns the error reason from a failed result event' do
      expect(described_class.error_message(fixture('error'))).to eq('Rate limit exceeded')
    end

    it 'joins errors array when present on a failed result event' do
      jsonl = jsonl_stream(result_event(is_error: true, errors: ['err one', 'err two'], result: 'fallback'))
      expect(described_class.error_message(jsonl)).to eq('err one; err two')
    end

    it 'falls back to a generic reason when a failed result gives none' do
      jsonl = jsonl_stream(result_event(is_error: true, result: '   '))
      expect(described_class.error_message(jsonl)).to eq('the agent failed and gave no reason')
    end

    it 'reports when a non-error stream gave no final message' do
      jsonl = jsonl_stream(assistant_event('  '), result_event(result: '  '))
      expect(described_class.error_message(jsonl)).to eq('the agent gave no final message')
    end
  end

  describe '.exit_detail' do
    it 'prefers an explicit failed result reason over stderr' do
      expect(described_class.exit_detail(fixture('error'), "stderr line\n")).to eq('Rate limit exceeded')
    end

    it 'uses the first nonblank stderr line for startup, auth, trust, and unknown-model errors' do
      expect(described_class.exit_detail('', "\n⚠ Workspace Trust Required\n\n  details\n"))
        .to eq('⚠ Workspace Trust Required')
      expect(described_class.exit_detail('', "Cannot use this model: nope. Available models: auto\n"))
        .to eq('Cannot use this model: nope. Available models: auto')
    end

    it 'uses stderr when the stream has partial events but no result event (real CLI failure shape)' do
      jsonl = jsonl_stream({ 'type' => 'system', 'subtype' => 'init' }, assistant_event('partial'))
      expect(described_class.exit_detail(jsonl, "Error: rate limit exceeded\n"))
        .to eq('Error: rate limit exceeded')
    end

    it 'falls back to result-level error_message when stderr is empty' do
      jsonl = jsonl_stream(result_event(is_error: true, result: ''))
      expect(described_class.exit_detail(jsonl, '')).to eq('the agent failed and gave no reason')
    end

    it 'returns NO_ERROR_OUTPUT when stdout and stderr have no error info' do
      expect(described_class.exit_detail('', "  \n")).to eq(AgentCouncil::Harnesses::Harness::NO_ERROR_OUTPUT)
    end
  end

  describe '.warnings' do
    it 'returns empty when no tool calls were rejected' do
      expect(described_class.warnings(fixture('success'))).to eq([])
    end

    it 'reports rejected tool calls with normalized tool name and target' do
      expect(described_class.warnings(fixture('denied')))
        .to eq(['Cursor Agent refused 1 tool call: shell (pwd)'])
    end

    it 'deduplicates identical calls, collapses whitespace, shortens long targets, and caps listed calls' do
      long_cmd = "git log #{'--oneline ' * 15}".strip
      events = [
        rejected_tool_event('shellToolCall', args: { 'command' => "git\n  status" }),
        rejected_tool_event('shellToolCall', args: { 'command' => 'git status' }),
        rejected_tool_event('editToolCall', args: { 'path' => 'lib/foo.rb' }),
        rejected_tool_event('readToolCall', args: { 'file_path' => '/etc/secret' }),
        rejected_tool_event('grepToolCall', args: { 'pattern' => 'TODO' }),
        rejected_tool_event('fetchToolCall', args: { 'url' => 'https://example.com' }),
        rejected_tool_event('shellToolCall', args: { 'command' => long_cmd }),
      ]
      warnings = described_class.warnings(jsonl_stream(*events))
      expect(warnings).to eq([
        'Cursor Agent refused 7 tool calls: shell (git status); edit (lib/foo.rb); ' \
          'read (/etc/secret); grep (TODO); fetch (https://example.com); and 1 more',
      ])
    end

    it 'shortens a long command target to MAX_TARGET_LENGTH' do
      long_cmd = 'a' * 100
      jsonl = jsonl_stream(rejected_tool_event('shellToolCall', args: { 'command' => long_cmd }))
      expect(described_class.warnings(jsonl))
        .to eq(["Cursor Agent refused 1 tool call: shell (#{'a' * 80}...)"])
    end

    it 'handles rejected tool calls with no target and target only in rejected payload' do
      jsonl = jsonl_stream(
        rejected_tool_event('mcpToolCall', args: {}),
        rejected_tool_event('shellToolCall', args: nil, rejected: { 'command' => 'rm -rf x' })
      )
      expect(described_class.warnings(jsonl))
        .to eq(['Cursor Agent refused 2 tool calls: mcp; shell (rm -rf x)'])
    end

    it 'reports permissionDenied tool calls (e.g. write/delete blocked by permissions.deny)' do
      denied_write = {
        'type'      => 'tool_call',
        'subtype'   => 'completed',
        'tool_call' => {
          'writeToolCall' => {
            'args'   => { 'path' => 'lib/foo.rb' },
            'result' => { 'permissionDenied' => { 'reason' => 'denied by permissions.deny' } },
          },
        },
      }
      expect(described_class.warnings(jsonl_stream(denied_write)))
        .to eq(['Cursor Agent refused 1 tool call: write (lib/foo.rb)'])
    end

    it 'ignores falsy rejected or permissionDenied result flags' do
      non_denial = {
        'type'      => 'tool_call',
        'subtype'   => 'completed',
        'tool_call' => {
          'shellToolCall' => {
            'args'   => { 'command' => 'pwd' },
            'result' => { 'rejected' => false, 'permissionDenied' => false },
          },
        },
      }
      expect(described_class.warnings(jsonl_stream(non_denial))).to eq([])
    end
  end
end
