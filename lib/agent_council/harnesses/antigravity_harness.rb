# frozen_string_literal: true

# AgentCouncil::Harnesses::AntigravityHarness — all knowledge specific to
# the Google Antigravity CLI harness: how to invoke `agy` for one agent,
# with its session permission denials and the shared read-only scaffolding,
# and how to read its stream-json output afterward.
#
# AgentCouncil is harness-agnostic and finds this class through
# AgentCouncil::Harnesses (lib/agent_council/harnesses.rb), by its NAME.
# Authentication and billing are left to Antigravity: an agent uses
# whatever account or provider `agy` would at the user's terminal (Google AI
# subscription, Gemini API key, or Vertex AI).

require 'json'
require_relative 'harness'

module AgentCouncil
  module Harnesses
    class AntigravityHarness < Harness
      NAME = 'agy'

      # Session-only permission overrides merged over the user's settings.json
      # (never saved):
      # - write_file(*) withholds the file-editing tools (write_file, edit_file)
      #   while preserving the user's allow rules (e.g. MCP servers);
      # - execute_url(*) withholds browser actions that act outside the machine;
      # - download_url(*) withholds direct URL downloads to disk.
      # Shell commands stay governed by the user's agy settings and terminal
      # sandbox (where commands can still write $TMPDIR).
      SETTINGS = JSON.generate(
        'permissions' => { 'deny' => %w[write_file(*) execute_url(*) download_url(*)] }
      ).freeze

      # Invocation for one agent. The prompt is not part of argv: agy's -p
      # flag takes a string argument rather than reading stdin, so we use
      # --input-format stream-json instead (see stdin_data), which reads one
      # NDJSON user message per line and finishes cleanly on EOF. provider is
      # not passed: agy takes none, so an entry's provider only labels the
      # agent. --model comes before --settings so the model slug stays near
      # the start of the command line.
      def self.argv(_provider, model)
        [
          NAME,
          '--input-format', 'stream-json',   # NDJSON user message on stdin
          '--output-format', 'stream-json',  # JSONL event stream on stdout
          '--disable-slash-commands',        # keep prompts starting with '/' literal
          '--model', model,
          '--settings', SETTINGS
        ]
      end

      # One NDJSON user-message line for --input-format stream-json. agy has
      # no system-prompt flag or settings key, so the shared read-only
      # scaffolding is prepended to the user message.
      def self.stdin_data(prompt)
        str = prompt.to_s
        clean_prompt =
          if str.encoding == Encoding::UTF_8
            str.scrub
          else
            str.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
          end
        text = "#{Harnesses.scaffold_text}\n\n#{clean_prompt}"
        "#{JSON.generate('event' => 'user', 'message' => { 'content' => text })}\n"
      end

      # --- event stream reading ---

      # The payload hashes for events whose 'event' key equals name, in order.
      # Antigravity keys its stream by 'event' (with the payload under a key
      # of the same name), not by 'type', so Harness.last_event does not apply.
      def self.payloads(jsonl, name)
        events(jsonl).filter_map do |event|
          payload = event[name] if event['event'] == name
          payload if payload.is_a?(Hash)
        end
      end
      private_class_method :payloads

      # The agent's terminal result payload, or nil if the stream has none
      # (e.g. for an agent killed with SIGKILL).
      def self.result_event(jsonl)
        payloads(jsonl, 'result').last
      end
      private_class_method :result_event

      # The agent's response steps, grouped by step_index in order, with each
      # step's streamed text_delta fragments joined.
      def self.assistant_messages(jsonl)
        steps = payloads(jsonl, 'step_update').select { |step| step['step_type'] == 'agent_response' }
        steps.group_by { |step| step['step_index'] }.map do |index, group|
          text = group.filter_map { |step| step['text_delta'] if step['text_delta'].is_a?(String) }.join
          { 'step_index' => index, 'text' => text }
        end
      end

      # Finish reasons indicating a run was cut off or failed even if status
      # is reported as "SUCCESS".
      UNUSABLE_FINISH_REASONS = %w[
        print_timeout interrupted error length content-filter max_tokens
      ].freeze

      # The final response: the result payload's text, for an agent that
      # succeeded without an unusable finished_reason.
      def self.final_response(jsonl)
        result = result_event(jsonl)
        return nil unless result && result['status'] == 'SUCCESS'
        return nil if UNUSABLE_FINISH_REASONS.include?(result['finished_reason'])

        nonblank_text(result['response'])
      end

      # Our usage keys, each mapped to Antigravity's name for it. Antigravity's
      # input_tokens excludes cache_read_tokens, and its output_tokens includes
      # thinking_tokens; it reports neither cache writes nor cost.
      USAGE_KEYS = { 'input'      => 'input_tokens',
                     'output'     => 'output_tokens',
                     'cache_read' => 'cache_read_tokens' }.freeze

      # Token usage as AgentCouncil expects it (see Harness), from the
      # terminal result event alone: it totals all steps in the run, whereas
      # step_update usage is per-step. Antigravity prices nothing, so there is
      # no 'cost'. nil when the stream has no result event or reports no usage.
      def self.usage(jsonl)
        result = result_event(jsonl)
        usage = result && result['usage']
        return nil unless usage.is_a?(Hash)

        totals = USAGE_KEYS.transform_values { |key| count(usage[key]) }.merge('cache_write' => 0)
        usage_result(totals)
      end

      # Why the agent produced no usable report, or nil. A failed or
      # interrupted run has a result event with status other than "SUCCESS"
      # (e.g. "ERROR") or an unusable finished_reason; one that succeeded
      # with no text is reported as such (noting any refused actions).
      def self.error_message(jsonl)
        result = result_event(jsonl)
        return agy_error_line(jsonl) || 'the stream has no result event' unless result

        unless result['status'] == 'SUCCESS'
          return error_reason(result) || missing_reason(result)
        end

        reason = result['finished_reason']
        return "stopped early (reason: #{reason})" if UNUSABLE_FINISH_REASONS.include?(reason)
        return nil if nonblank_text(result['response'])

        actions = denied_action_names(result)
        return "the result event has no text (refused: #{actions.join(', ')})" unless actions.empty?

        'the result event has no text'
      end

      # An AGY_ERROR line emitted when agy fails without a result event (e.g.
      # on stderr for print-timeout or startup errors). Extracts short_error
      # (or message/error/status/code) from a JSON payload after "AGY_ERROR:"
      # when present, else returns the stripped line.
      def self.agy_error_line(text)
        line = text.each_line.map(&:strip).find { |l| l.start_with?('AGY_ERROR') }
        return nil unless line

        payload = line.sub(/\AAGY_ERROR:?\s*/, '')
        parsed = begin
          JSON.parse(payload)
        rescue JSON::ParserError
          nil
        end
        if parsed.is_a?(Hash)
          keys = %w[short_error message error status code]
          return nonblank_strings(keys.map { |k| parsed[k] }).first || line
        end

        line
      end
      private_class_method :agy_error_line

      # The reason a failed result payload gives, or nil if it gives none.
      # Falls back to finished_reason when error is blank.
      def self.error_reason(result)
        error = nonblank_text(result['error'])&.strip
        return error if error

        reason = nonblank_text(result['finished_reason'])&.strip
        "stopped early (reason: #{reason})" if reason
      end
      private_class_method :error_reason

      def self.missing_reason(result)
        return 'the result event has no status' unless nonblank_text(result['status'])

        'the agent failed and gave no reason'
      end
      private_class_method :missing_reason

      # Why an agent that exited nonzero failed. Antigravity explains failures
      # (unknown model, interruption, auth/quota errors) in a result event with
      # status != "SUCCESS", so that comes first; otherwise an AGY_ERROR line
      # on stderr or stdout, then stderr's first line, then any stream-level
      # error (e.g. a blank result), else NO_ERROR_OUTPUT.
      def self.exit_detail(stdout, stderr)
        result = result_event(stdout)
        reason = error_reason(result) if result && result['status'] != 'SUCCESS'
        return reason if reason

        agy_error_line(stderr) ||
          agy_error_line(stdout) ||
          first_line(stderr) ||
          (error_message(stdout) if result) ||
          NO_ERROR_OUTPUT
      end

      # Warnings about an agent, succeeded or not: the tool calls Antigravity
      # soft-denied because headless mode cannot prompt for approval, reported
      # in the result event's denied_actions list.
      def self.warnings(jsonl)
        result = result_event(jsonl)
        denials = result && result['denied_actions']
        return [] unless denials.is_a?(Array) && !denials.empty?

        actions = denied_action_names(result)
        [listing("Antigravity refused #{denials.size} tool call#{'s' unless denials.size == 1}",
          actions, MAX_LISTED_ACTIONS)]
      end

      # Distinct refused actions named in a warning, so an agent refused many
      # times still gets a warning of a readable length.
      MAX_LISTED_ACTIONS = 5

      # Distinct labels for a result event's denied_actions list, in order.
      def self.denied_action_names(result)
        denials = result && result['denied_actions']
        return [] unless denials.is_a?(Array)

        denials.map { |denial| denied_action(denial) }.uniq
      end
      private_class_method :denied_action_names

      # A refused action's label: its display_name (e.g. "Bash"), else its
      # action key (e.g. "command"), else "unknown tool".
      def self.denied_action(denial)
        return 'unknown tool' unless denial.is_a?(Hash)

        nonblank_strings([denial['display_name'], denial['action']]).first || 'unknown tool'
      end
      private_class_method :denied_action
    end
  end
end
