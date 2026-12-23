# frozen_string_literal: true

# Focused tests for the OhMyPi (omp) harness in
# lib/agent_council/harnesses/omp_harness.rb (no model calls). The streams
# in spec/fixtures/omp were recorded from real `omp` 19.1.1 invocations
# (`-p --mode json --no-session --no-title --no-lsp --no-pty --tools read,grep,glob,bash
# --model openai-codex/gpt-5.6-luna --append-system-prompt ...`; `--allow-home`
# was added to argv afterward), trimmed to relevant events with session IDs
# zeroed, local paths replaced by /repo, and reasoning signatures removed:
#   success.jsonl         — read lib/agent_council/version.rb and reply with version
#   approval_denied.jsonl — --approval-mode always-ask refusing a bash call
# Run with: rspec
require 'spec_helper'

RSpec.describe AgentCouncil::Harnesses::OmpHarness do
  def fixture(name) = harness_fixture('omp', name)

  describe '.argv' do
    let(:argv) { described_class.argv('openai-codex', 'gpt-5.6-luna') }

    it 'invokes omp non-interactively with JSON output, --allow-home, and ephemeral/headless flags' do
      expect(argv.first).to eq('omp')
      expect(argv).to include('-p', '--allow-home', '--no-session', '--no-title', '--no-lsp', '--no-pty')
      expect(argv.each_cons(2)).to include(['--mode', 'json'])
    end

    it 'selects the configured provider and model as provider/model' do
      expect(argv.each_cons(2)).to include(['--model', 'openai-codex/gpt-5.6-luna'])
      expect(argv).not_to include('--provider')
    end

    # Safety-critical: agents must be analyzers, not modifiers. The exact
    # built-in list, so a write-capable built-in added to it fails here.
    it 'allowlists only the read-only and shell built-in tools' do
      expect(argv[argv.index('--tools') + 1].split(','))
        .to contain_exactly('read', 'grep', 'glob', 'bash')
    end

    it 'leaves approval mode to the user omp config' do
      expect(argv).not_to include('--approval-mode')
      expect(argv).not_to include('--auto-approve')
    end

    it 'appends the shared scaffolding file to the system prompt' do
      path = argv[argv.index('--append-system-prompt') + 1]
      expect(path).to eq(AgentCouncil::Harnesses::SCAFFOLD_PATH)
      expect(File.read(path, encoding: 'UTF-8')).to eq(AgentCouncil::Harnesses.scaffold_text)
    end
  end

  describe '.model_label' do
    it 'splits provider/model on the first slash' do
      expect(described_class.model_label(described_class.argv('openrouter', 'anthropic/claude-opus')))
        .to eq('openrouter / anthropic/claude-opus')
    end

    it 'falls back to Harness.model_label when --model has no slash or --provider is given' do
      expect(described_class.model_label(['omp', '-p', '--model', 'opus'])).to eq('opus')
      words = %w[omp -p --provider openrouter --model anthropic/claude]
      expect(described_class.model_label(words)).to eq('openrouter / anthropic/claude')
    end
  end

  describe '.assistant_messages' do
    it 'returns assistant messages from message_end events, in order' do
      messages = described_class.assistant_messages(fixture('success'))
      expect(messages.size).to eq(2)
      expect(messages.map { |m| m['stopReason'] }).to eq(%w[toolUse stop])
    end

    it 'skips unparseable lines and non-object JSON lines' do
      stream = "garbage\n123\n\"str\"\n[1,2]\nnull\n" + fixture('success')
      expect(described_class.assistant_messages(stream).size).to eq(2)
    end
  end

  describe '.final_response' do
    it 'returns the text of the final assistant message' do
      expect(described_class.final_response(fixture('success'))).to eq('0.6.0.pre')
    end

    it 'joins multiple text blocks in one message with newlines and ignores thinking' do
      stream = '{"type":"message_end","message":{"role":"assistant",' \
               '"content":[{"type":"thinking","thinking":"secret"},' \
               '{"type":"text","text":"First."},{"type":"text","text":"Second."}],"stopReason":"stop"}}'
      expect(described_class.final_response(stream)).to eq("First.\nSecond.")
    end

    it 'falls back to an earlier assistant message when the last one has no text or only whitespace' do
      stream = <<~JSONL
        {"type":"message_end","message":{"role":"assistant","content":[{"type":"text","text":"real report"}],"stopReason":"toolUse"}}
        {"type":"message_end","message":{"role":"assistant","content":[{"type":"thinking","thinking":"hmm"},{"type":"text","text":"   \\n  "}],"stopReason":"stop"}}
      JSONL
      expect(described_class.final_response(stream)).to eq('real report')
    end

    it 'ignores non-Hash and non-String content entries' do
      content = ['bad', { type: 'text', text: 123 }, { type: 'text', text: 'ok' }]
      stream = JSON.generate(type: 'message_end',
        message: { role: 'assistant', content: content, stopReason: 'stop' })
      expect(described_class.final_response(stream)).to eq('ok')
    end

    it 'returns nil when there is no assistant text' do
      stream = '{"type":"message_end","message":{"role":"user","content":[{"type":"text","text":"hi"}]}}'
      expect(described_class.final_response(stream)).to be_nil
    end
  end

  describe '.usage' do
    it 'sums usage and cost across turns from a recorded stream' do
      expect(described_class.usage(fixture('success'))).to eq(
        'input' => 6580, 'output' => 49, 'cache_read' => 0, 'cache_write' => 0, 'cost' => 0.001375
      )
    end

    it 'includes cacheRead, cacheWrite, and toolResult usage' do
      stream = <<~JSONL
        {"type":"message_end","message":{"role":"assistant","content":[],"usage":{"input":100,"output":20,"cacheRead":50,"cacheWrite":10,"cost":{"total":0.002}}}}
        {"type":"message_end","message":{"role":"toolResult","content":[],"usage":{"input":30,"output":5,"cacheRead":0,"cacheWrite":0,"cost":{"total":0.0005}}}}
      JSONL
      expect(described_class.usage(stream)).to eq(
        'input' => 130, 'output' => 25, 'cache_read' => 50, 'cache_write' => 10, 'cost' => 0.0025
      )
    end

    it 'omits cost when zero or absent and returns nil when all counts are zero' do
      no_cost = '{"type":"message_end","message":{"role":"assistant","content":[],' \
                '"usage":{"input":10,"output":5}}}'
      expect(described_class.usage(no_cost))
        .to eq('input' => 10, 'output' => 5, 'cache_read' => 0, 'cache_write' => 0)

      all_zero = '{"type":"message_end","message":{"role":"assistant","content":[],' \
                 '"usage":{"input":0,"output":0}}}'
      expect(described_class.usage(all_zero)).to be_nil

      malformed = '{"type":"message_end","message":{"role":"assistant","content":[],' \
                  '"usage":{"input":"bad","output":-5,"cost":"bad"}}}'
      expect(described_class.usage(malformed)).to be_nil
    end
  end

  describe '.error_message' do
    it 'is nil for a completed stream' do
      expect(described_class.error_message(fixture('success'))).to be_nil
    end

    it 'returns errorMessage from the last assistant message' do
      stream = '{"type":"message_end","message":{"role":"assistant","content":[],"stopReason":"error",' \
               '"errorMessage":"401 Unauthorized"}}'
      expect(described_class.error_message(stream)).to eq('401 Unauthorized')
    end

    it 'reports unusable stop reasons when errorMessage is absent or blank' do
      %w[length aborted error].each do |reason|
        stream = JSON.generate(type: 'message_end',
          message: { role: 'assistant', content: [{ type: 'text', text: 'cut' }],
                     stopReason: reason, errorMessage: ' ' })
        expect(described_class.error_message(stream)).to eq("stopped early (stopReason: #{reason})")
      end
    end

    it 'ignores an earlier turn error when a later turn succeeded' do
      stream = <<~JSONL
        {"type":"message_end","message":{"role":"assistant","content":[],"stopReason":"error","errorMessage":"transient"}}
        {"type":"message_end","message":{"role":"assistant","content":[{"type":"text","text":"ok"}],"stopReason":"stop"}}
      JSONL
      expect(described_class.error_message(stream)).to be_nil
    end

    it 'catches a cut-off saved message even if a text-less stop message followed it' do
      stream = <<~JSONL
        {"type":"message_end","message":{"role":"assistant","content":[{"type":"text","text":"partial"}],"stopReason":"length"}}
        {"type":"message_end","message":{"role":"assistant","content":[{"type":"thinking","thinking":"done"}],"stopReason":"stop"}}
      JSONL
      expect(described_class.error_message(stream)).to eq('stopped early (stopReason: length)')
    end

    it 'prefers a nonblank errorMessage over an unusable stopReason on the other candidate' do
      stream = <<~JSONL
        {"type":"message_end","message":{"role":"assistant","content":[{"type":"text","text":"partial"}],"stopReason":"length"}}
        {"type":"message_end","message":{"role":"assistant","content":[],"stopReason":"error","errorMessage":"rate limited"}}
      JSONL
      expect(described_class.error_message(stream)).to eq('rate limited')
    end
  end

  describe '.exit_detail' do
    it 'prefers a stream error over stderr' do
      stream = '{"type":"message_end","message":{"role":"assistant","content":[],"stopReason":"error",' \
               '"errorMessage":"quota exceeded"}}'
      expect(described_class.exit_detail(stream, 'generic stderr')).to eq('quota exceeded')
    end

    it 'falls back to the last error-level notice event (ignoring non-errors, supporting text)' do
      stream = <<~JSONL
        {"type":"notice","level":"error","message":"earlier error"}
        {"type":"notice","level":"warning","message":"just a warning"}
        {"type":"notice","level":"error","text":"Cost limit ($1.00) reached"}
      JSONL
      expect(described_class.exit_detail(stream, '')).to eq('Cost limit ($1.00) reached')
    end

    it 'falls back to the first nonblank line of stderr when stdout has no stream error' do
      stderr = "\nModel \"openai-codex/nonexistent\" not found\n\nSet an API key...\n"
      expect(described_class.exit_detail('', stderr))
        .to eq('Model "openai-codex/nonexistent" not found')
    end

    it 'returns NO_ERROR_OUTPUT when neither stream nor stderr has a reason' do
      expect(described_class.exit_detail('', "  \n")).to eq(AgentCouncil::Harnesses::Harness::NO_ERROR_OUTPUT)
    end
  end

  describe '.warnings' do
    it 'is empty when no tool calls were refused' do
      expect(described_class.warnings(fixture('success'))).to eq([])
    end

    it 'warns when omp refused a tool call for want of approval' do
      expect(described_class.warnings(fixture('approval_denied')))
        .to eq(['OhMyPi refused a tool call for want of approval (bash)'])
    end

    it 'counts multiple refused calls, matches provider safety checks, and strips/deduplicates tool names' do
      refusal = 'Tool "bash" requires approval but no interactive UI available.'
      safety = 'Tool "mcp__cov_loupe_version" has pending provider safety checks ' \
               'but no interactive UI is available.'
      settings = 'Changing settings requires user approval, but this session has no interactive UI.'
      channel = 'Tool "bash" requires approval, which this channel cannot request.'
      prelude = 'Eval prelude "py" requires approval but no interactive UI is available.'
      stream = [
        { type: 'message_end', message: { role: 'toolResult', toolName: ' bash ', isError: true,
                                          content: [{ type: 'text', text: refusal }] } },
        { type: 'message_end', message: { role: 'toolResult', toolName: 'mcp__cov_loupe_version',
                                          isError: true, content: [{ type: 'text', text: safety }] } },
        { type: 'message_end', message: { role: 'toolResult', toolName: 'bash', isError: true,
                                          content: [{ type: 'text', text: settings }] } },
        { type: 'message_end', message: { role: 'toolResult', toolName: 'bash', isError: true,
                                          content: [{ type: 'text', text: channel }] } },
        { type: 'message_end', message: { role: 'toolResult', toolName: 'eval', isError: true,
                                          content: [{ type: 'text', text: prelude }] } },
      ].map { |e| JSON.generate(e) }.join("\n")
      expect(described_class.warnings(stream))
        .to eq(['OhMyPi refused 5 tool calls for want of approval (bash, mcp__cov_loupe_version, eval)'])
    end

    it 'uses unknown tool when a refused toolResult has no toolName' do
      text = 'Tool requires approval but no interactive UI available.'
      stream = JSON.generate(type: 'message_end',
        message: { role: 'toolResult', isError: true, content: [{ type: 'text', text: text }] })
      expect(described_class.warnings(stream))
        .to eq(['OhMyPi refused a tool call for want of approval (unknown tool)'])
    end

    it 'caps listed tool names at MAX_WARNED_TOOLS' do
      text = 'Tool requires approval but no interactive UI available.'
      stream = (1..6).map do |i|
        JSON.generate(type: 'message_end',
          message: { role: 'toolResult', toolName: "t#{i}", isError: true,
                     content: [{ type: 'text', text: text }] })
      end.join("\n")
      expect(described_class.warnings(stream))
        .to eq(['OhMyPi refused 6 tool calls for want of approval (t1, t2, t3, t4, t5, and 1 more)'])
    end

    it 'ignores ordinary tool errors, even when they quote the refusal phrase mid-output' do
      stream = JSON.generate(type: 'message_end',
        message: { role: 'toolResult', toolName: 'bash', isError: true,
                   content: [{ type: 'text',
                               text: 'grep matched: requires approval but no interactive UI available' }] })
      expect(described_class.warnings(stream)).to eq([])
    end
  end
end
