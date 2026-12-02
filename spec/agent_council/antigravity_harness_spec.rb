# frozen_string_literal: true

# Focused tests for the Antigravity-specific behavior in
# lib/agent_council/harnesses/antigravity_harness.rb (no model calls). The
# streams in spec/fixtures/antigravity were recorded from real
# `agy --input-format stream-json --output-format stream-json` invocations
# (Antigravity CLI 1.5.22), trimmed to a few tools, with local paths replaced
# by /repo and conversation IDs renumbered. soft_denied.jsonl was recorded
# with --settings '{"permissions":{"ask":["command(*)"]}}', unknown_model.jsonl
# with --model nonexistent-model-xyz, and interrupted.jsonl by sending SIGTERM
# to agy's process group while a shell command ran. Run with: rspec
require 'spec_helper'

RSpec.describe AgentCouncil::Harnesses::AntigravityHarness do
  def fixture(name) = harness_fixture('antigravity', name)

  # A stream of just a result event with the given fields.
  def result_stream(fields)
    jsonl_stream('event' => 'result', 'result' => { 'status' => 'SUCCESS' }.merge(fields))
  end

  describe '.argv' do
    let(:argv) { described_class.argv('google', 'gemini-4-neon-high') }

    def value_of(flag) = argv[argv.index(flag) + 1]

    it 'invokes agy with stream-json input/output and slash commands disabled' do
      expect(argv.first).to eq('agy')
      expect(argv & %w[-p --print --dangerously-skip-permissions]).to be_empty
      expect(value_of('--input-format')).to eq('stream-json')
      expect(value_of('--output-format')).to eq('stream-json')
      expect(argv).to include('--disable-slash-commands')
    end

    it 'selects the configured model early in argv and passes no provider' do
      expect(value_of('--model')).to eq('gemini-4-neon-high')
      expect(argv).not_to include('google')
      expect(argv.index('--model')).to be < argv.index('--settings')
    end

    # Safety-critical: deny file-editing tools, browser actions, and direct
    # URL downloads without bypassing the user's own sandbox or MCP allow rules.
    it 'denies write_file(*), execute_url(*), and download_url(*) via session settings' do
      settings = JSON.parse(value_of('--settings'))
      expect(settings).to eq('permissions' => { 'deny' => %w[write_file(*) execute_url(*) download_url(*)] })
    end
  end

  describe '.stdin_data' do
    it 'prepends the shared scaffolding and wraps the prompt as one NDJSON user message' do
      line = described_class.stdin_data("/help\nAnalyze \"this\" $(cmd) `ticks` café")
      expect(line).to end_with("\n")
      expect(line.lines.size).to eq(1)
      parsed = JSON.parse(line)
      expect(parsed['event']).to eq('user')
      content = parsed.dig('message', 'content')
      expect(content).to start_with(AgentCouncil::Harnesses.scaffold_text)
      expect(content).to end_with("/help\nAnalyze \"this\" $(cmd) `ticks` café")
    end

    it 'scrubs invalid UTF-8 bytes and transcodes non-UTF-8 strings cleanly' do
      bad = "prompt \xFF\xFE end".dup.force_encoding(Encoding::UTF_8)
      parsed = JSON.parse(described_class.stdin_data(bad))
      expect(parsed.dig('message', 'content')).to include("prompt \uFFFD\uFFFD end")

      latin1 = "caf\xE9".dup.force_encoding(Encoding::ISO_8859_1)
      expect(JSON.parse(described_class.stdin_data(latin1)).dig('message', 'content')).to end_with('café')
    end

    it 'serializes large prompts onto one valid NDJSON line' do
      large = "line\n" * 50_000
      ndjson = described_class.stdin_data(large)
      expect(ndjson.lines.size).to eq(1)
      expect(JSON.parse(ndjson).dig('message', 'content')).to end_with(large)
    end
  end

  describe 'a successful agent' do
    let(:stream) { fixture('success') }

    it "reads the result event's text as the final response" do
      expect(described_class.final_response(stream))
        .to eq("Command exited with code 0. Output:\n\n```\n/repo\nscratch-ok\n```\n")
    end

    it 'reports no error and no warnings' do
      expect(described_class.error_message(stream)).to be_nil
      expect(described_class.warnings(stream)).to eq([])
    end

    # Antigravity's input_tokens excludes cache_read_tokens, and its
    # output_tokens includes thinking_tokens; neither cache_write nor cost
    # is reported.
    it "reads the agent's usage from the result event with no cost" do
      expect(described_class.usage(stream))
        .to eq('input' => 13_699, 'output' => 231, 'cache_read' => 9310, 'cache_write' => 0)
      expect(described_class.usage(stream)).not_to have_key('cost')
    end

    it 'groups agent_response steps and joins their streamed text deltas' do
      messages = described_class.assistant_messages(stream)
      expect(messages.size).to eq(2)
      expect(messages.first).to eq('step_index' => 1, 'text' => '')
      expect(messages.last).to eq(
        'step_index' => 3,
        'text'       => "Command exited with code 0. Output:\n\n```\n/repo\nscratch-ok\n```\n"
      )
    end
  end

  describe 'failed agents' do
    {
      'unknown_model' => /\Ainvalid model selection \(--model "nonexistent-model-xyz"/,
      'interrupted'   => 'interrupted',
    }.each do |name, reason|
      it "explains a #{name.tr('_', ' ')} failure from its stream" do
        stream = fixture(name)
        expect(described_class.error_message(stream)).to match(reason)
        expect(described_class.exit_detail(stream, '')).to match(reason)
        expect(described_class.final_response(stream)).to be_nil
      end
    end

    it 'prefers the stream to stderr' do
      expect(described_class.exit_detail(fixture('unknown_model'), "error: noisy stderr\n"))
        .to start_with('invalid model selection')
    end

    it 'still reads the usage of an interrupted agent that reached the model' do
      expect(described_class.usage(fixture('interrupted')))
        .to eq('input' => 11_322, 'output' => 157, 'cache_read' => 0, 'cache_write' => 0)
    end

    it 'reports no usage for an agent that never reached a model' do
      expect(described_class.usage(fixture('unknown_model'))).to be_nil
    end

    it 'falls back to stderr when the stream has no result event' do
      expect(described_class.exit_detail('', "\nfatal: crashed\n")).to eq('fatal: crashed')
      expect(described_class.exit_detail('not json', '')).to eq('no error output')
    end

    it 'surfaces an AGY_ERROR line on stderr or stdout, parsing short_error JSON when present' do
      plain = 'AGY_ERROR: authentication required'
      expect(described_class.error_message("#{plain}\n")).to eq(plain)
      expect(described_class.exit_detail('', "noise\n#{plain}\n")).to eq(plain)
      short = 'AGY_ERROR: {"short_error":"print mode timed out"}'
      expect(described_class.exit_detail('', "#{short}\n")).to eq('print mode timed out')
      fallback = 'AGY_ERROR: {"code":"timeout","message":"timed out"}'
      expect(described_class.exit_detail('', "#{fallback}\n")).to eq('timed out')
    end

    it 'falls back to stderr when the result event reports no error' do
      expect(described_class.exit_detail(result_stream('response' => 'ok'), 'oops')).to eq('oops')
    end

    it 'falls back to stderr when a failed result event gives no reason' do
      stream = result_stream('status' => 'ERROR', 'error' => ' ')
      expect(described_class.exit_detail(stream, "real cause\n")).to eq('real cause')
      expect(described_class.exit_detail(stream, '')).to eq('the agent failed and gave no reason')
    end

    it "prefers stderr to the stream's other problems, which it falls back to without stderr" do
      stream = result_stream('response' => ' ')
      expect(described_class.exit_detail(stream, "real cause\n")).to eq('real cause')
      expect(described_class.exit_detail(stream, '')).to eq('the result event has no text')
    end

    it 'treats a stream without a result event as failed' do
      stream = fixture('success').lines.reject { |line| line.include?('"event":"result"') }.join
      expect(described_class.error_message(stream)).to eq('the stream has no result event')
      expect(described_class.final_response(stream)).to be_nil
      expect(described_class.usage(stream)).to be_nil
    end

    it 'reports a result event that succeeded with no text' do
      expect(described_class.error_message(fixture('soft_denied')))
        .to eq('the result event has no text (refused: Bash)')
      expect(described_class.error_message(result_stream('response' => ' ')))
        .to eq('the result event has no text')
      expect(described_class.error_message(result_stream({}))).to eq('the result event has no text')
    end

    it 'treats a SUCCESS result with an unusable finished_reason as failed' do
      %w[print_timeout interrupted error length content-filter max_tokens].each do |reason|
        stream = result_stream('response' => 'partial', 'finished_reason' => reason)
        expect(described_class.final_response(stream)).to be_nil
        expect(described_class.error_message(stream)).to eq("stopped early (reason: #{reason})")
      end
    end

    it 'falls back to finished_reason when a failed result has a blank error' do
      stream = result_stream('status' => 'ERROR', 'error' => '', 'finished_reason' => 'print_timeout')
      expect(described_class.error_message(stream)).to eq('stopped early (reason: print_timeout)')
      expect(described_class.exit_detail(stream, '')).to eq('stopped early (reason: print_timeout)')
    end

    it 'diagnoses a result event with no status' do
      stream = jsonl_stream('event' => 'result', 'result' => { 'response' => 'ok' })
      expect(described_class.final_response(stream)).to be_nil
      expect(described_class.error_message(stream)).to eq('the result event has no status')
    end

    it 'gives a reason for an error that states none' do
      stream = result_stream('status' => 'ERROR', 'error' => '')
      expect(described_class.error_message(stream)).to eq('the agent failed and gave no reason')
    end
  end

  describe '.warnings' do
    it 'warns of tool calls Antigravity soft-denied in headless mode' do
      expect(described_class.warnings(fixture('soft_denied')))
        .to eq(['Antigravity refused 1 tool call: Bash'])
    end

    it 'gives none when the result event lists no denials, or has no list' do
      expect(described_class.warnings(result_stream('denied_actions' => []))).to eq([])
      expect(described_class.warnings(result_stream({}))).to eq([])
      expect(described_class.warnings('')).to eq([])
    end

    it 'lists each refused action once, counting them all, and falls back from display_name to action' do
      denials = [
        { 'action' => 'command', 'display_name' => 'Bash' },
        { 'action' => 'command', 'display_name' => 'Bash' },
        { 'action' => 'mcp', 'display_name' => ' ' },
        'junk',
      ]
      stream = result_stream('denied_actions' => denials)
      expect(described_class.warnings(stream))
        .to eq(['Antigravity refused 4 tool calls: Bash; mcp; unknown tool'])
    end

    it 'names at most five distinct actions, counting the rest' do
      denials = (1..7).map { |n| { 'action' => "act#{n}", 'display_name' => "Tool#{n}" } }
      stream = result_stream('denied_actions' => denials)
      expect(described_class.warnings(stream))
        .to eq(['Antigravity refused 7 tool calls: Tool1; Tool2; Tool3; Tool4; Tool5; and 2 more'])
    end
  end
end
