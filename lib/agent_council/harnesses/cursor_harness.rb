# frozen_string_literal: true

# AgentCouncil::Harnesses::CursorHarness — all knowledge specific to the
# Cursor Agent CLI harness: how to invoke `agent` for one agent, with
# `--mode ask` and the shared read-only scaffolding, and how to read its
# `--output-format stream-json` event stream afterward.
#
# AgentCouncil is harness-agnostic and finds this class through
# AgentCouncil::Harnesses (lib/agent_council/harnesses.rb), by its NAME
# ('cursor'), while checking PATH and invoking its executable ('agent').
# Authentication and billing are left to Cursor: an agent uses whatever
# account (`agent login` or CURSOR_API_KEY) `agent` would at the user's
# terminal.

require_relative 'harness'

module AgentCouncil
  module Harnesses
    # env is Harness's default ({}): agent needs no variables beyond TMPDIR,
    # which run_agent sets. model_label is also Harness's default, reading
    # --model from the command line.
    class CursorHarness < Harness
      NAME = 'cursor'
      EXECUTABLE = 'agent'

      # Cursor's CLI binary is named `agent`, while the harness's config and
      # filename identifier is `cursor`.
      def self.executable
        EXECUTABLE
      end

      # Invocation for one agent. The substantive prompt is not part of argv;
      # it is piped to stdin. provider is not passed: `agent` takes none, so
      # an entry's provider only labels the agent.
      #
      # --mode ask puts the model in Cursor's read-only Q&A mode (reinforcing
      # the shared scaffolding) and rejects unapproved shell calls in -p mode
      # unless allowed by the user's Cursor CLI config. Neither --trust nor
      # --force/--yolo/--approve-mcps/--sandbox is passed: workspace trust,
      # shell/MCP permissions, and sandboxing follow the user's Cursor setup,
      # and any refused tool call is reported in warnings.
      def self.argv(_provider, model)
        [
          executable,
          '-p',                              # non-interactive print mode
          '--output-format', 'stream-json',  # JSONL event stream on stdout
          '--mode', 'ask',                   # read-only Q&A mode (reinforces scaffolding)
          '--model', model
        ]
      end

      # `agent` has no --append-system-prompt flag, so the shared read-only
      # scaffolding is prepended to the user prompt piped on stdin.
      def self.stdin_data(prompt)
        "#{Harnesses.scaffold_text}\n\n#{prompt}"
      end

      # --- event stream reading ---

      # The agent's result event: the last one, which ends the stream. nil if
      # there is none, e.g. for an agent that was killed or failed at startup.
      def self.result_event(jsonl)
        last_event(jsonl, 'result')
      end
      private_class_method :result_event

      # The message hashes of the stream's assistant events, in order.
      def self.assistant_messages(jsonl)
        events(jsonl).filter_map do |event|
          message = event['message'] if event['type'] == 'assistant'
          message if message.is_a?(Hash)
        end
      end

      # The final response: for an agent whose stream ended with a non-error
      # result event, the joined text of all assistant events after the last
      # tool_call event (or non-resumed retry event, when Cursor regenerates
      # the message from scratch). Cursor's `result['result']` concatenates
      # every assistant message (including pre-tool narration) without a
      # separator, so taking only the post-tool assistant messages avoids
      # gluing narration onto the report and refuses to salvage narration when
      # the final turn produced no text, while joining handles answers split
      # across multiple assistant events (e.g. a resumed retry) and skips any
      # trailing empty assistant event. Falls back to `result['result']` only
      # when the stream contains no assistant events at all.
      def self.final_response(jsonl)
        result = result_event(jsonl)
        return nil unless result && result['is_error'] != true

        stream = events(jsonl)
        has_assistant = stream.any? { |ev| ev['type'] == 'assistant' && ev['message'].is_a?(Hash) }
        return nonblank_text(result['result']) unless has_assistant

        reset_idx = stream.rindex do |ev|
          ev['type'] == 'tool_call' || (ev['type'] == 'retry' && ev['is_resume'] != true)
        end
        tail = reset_idx ? stream[(reset_idx + 1)..] : stream
        texts = tail.filter_map do |ev|
          extract_message_text(ev['message']) if ev['type'] == 'assistant' && ev['message'].is_a?(Hash)
        end
        nonblank_text(texts.join)
      end

      def self.extract_message_text(message)
        content = message['content']
        return content if content.is_a?(String)
        return nil unless content.is_a?(Array)

        parts = content.filter_map do |block|
          block['text'] if block.is_a?(Hash) && block['type'] == 'text' && block['text'].is_a?(String)
        end
        parts.empty? ? nil : parts.join
      end
      private_class_method :extract_message_text

      # Our usage keys, each mapped to Cursor Agent's name for it. Cursor's
      # inputTokens excludes both cacheReadTokens and cacheWriteTokens
      # (observed with 2026.10.22-27dcf5f), and no USD cost is reported.
      USAGE_KEYS = {
        'input'       => 'inputTokens',
        'output'      => 'outputTokens',
        'cache_read'  => 'cacheReadTokens',
        'cache_write' => 'cacheWriteTokens',
      }.freeze

      # Token usage as AgentCouncil expects it (see Harness), from the
      # terminal result event. nil when the stream has no result event or
      # reports no usage.
      def self.usage(jsonl)
        result = result_event(jsonl)
        usage = result && result['usage']
        return nil unless usage.is_a?(Hash)

        usage_result(USAGE_KEYS.transform_values { |key| count(usage[key]) })
      end

      # Why the agent produced no usable report, or nil.
      def self.error_message(jsonl)
        result = result_event(jsonl)
        return 'the stream has no result event' unless result
        return error_reason(result) || 'the agent failed and gave no reason' if result['is_error'] == true

        'the agent gave no final message' unless final_response(jsonl)
      end

      # The reason a failed result event gives, or nil if it gives none.
      def self.error_reason(result)
        errors = nonblank_strings(Array(result['errors']))
        return errors.join('; ') unless errors.empty?

        nonblank_strings([result['error'], result['result']]).first
      end
      private_class_method :error_reason

      # Why an agent that exited nonzero failed: an explicit error reason from
      # a failed result event if one was emitted, else stderr's first line
      # (covering auth, workspace trust, and unknown-model errors), else any
      # result-level error, else NO_ERROR_OUTPUT.
      def self.exit_detail(stdout, stderr)
        result = result_event(stdout)
        reason = error_reason(result) if result && result['is_error'] == true
        return reason if reason

        first_line(stderr) || (error_message(stdout) if result) || NO_ERROR_OUTPUT
      end

      # Maximum distinct refused calls named in a warning.
      MAX_LISTED_CALLS = 5

      # Characters of a refused call's target a warning shows.
      MAX_TARGET_LENGTH = 80

      # Argument keys that say what a refused call was for, in order of
      # preference: shell's command, file tools' path/file_path, search
      # pattern, or web-fetch url.
      TARGET_KEYS = %w[command path file_path pattern url].freeze

      # Result keys under `<name>ToolCall.result` that indicate a refused call:
      # `rejected` (e.g. unapproved shell calls) and `permissionDenied` (e.g.
      # write/delete calls blocked by `permissions.deny`).
      DENIAL_RESULT_KEYS = %w[rejected permissionDenied].freeze

      # Warnings about an agent, succeeded or not: tool calls Cursor Agent
      # refused in non-interactive mode (e.g. unapproved shell commands or
      # denied tools), reported as `tool_call` `completed` events whose inner
      # `<name>ToolCall.result` has a truthy `rejected` or `permissionDenied`.
      def self.warnings(jsonl)
        denials = denied_calls(jsonl)
        return [] if denials.empty?

        calls = denials.uniq.map do |tool, target|
          target ? "#{tool} (#{shorten(target, MAX_TARGET_LENGTH)})" : tool
        end
        [listing("Cursor Agent refused #{denials.size} tool call#{'s' unless denials.size == 1}",
          calls, MAX_LISTED_CALLS)]
      end

      def self.denied_calls(jsonl)
        events(jsonl).filter_map do |event|
          next unless event['type'] == 'tool_call' && event['subtype'] == 'completed'

          tool_call = event['tool_call']
          next unless tool_call.is_a?(Hash)

          rejected_tool_call(tool_call)
        end
      end
      private_class_method :denied_calls

      def self.rejected_tool_call(tool_call)
        name, body = tool_call.find do |_key, val|
          result = val['result'] if val.is_a?(Hash)
          result.is_a?(Hash) && DENIAL_RESULT_KEYS.any? { |key| result[key] }
        end
        return nil unless name

        tool = normalize_tool_name(name)
        denial_payloads = DENIAL_RESULT_KEYS.map { |key| body['result'][key] }
        sources = [body['args'], *denial_payloads].grep(Hash)
        target = nonblank_strings(sources.flat_map { |src| TARGET_KEYS.map { |key| src[key] } }).first
        target = target&.gsub(/\s+/, ' ')
        [tool, target]
      end
      private_class_method :rejected_tool_call

      def self.normalize_tool_name(name)
        cleaned = name.to_s.sub(/ToolCall\z/, '').strip
        cleaned.empty? ? 'unknown tool' : cleaned
      end
      private_class_method :normalize_tool_name
    end
  end
end
