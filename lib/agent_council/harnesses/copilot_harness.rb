# frozen_string_literal: true

# AgentCouncil::Harnesses::CopilotHarness — all knowledge specific to the
# GitHub Copilot CLI harness: how to invoke `copilot` for one agent, with
# its write-tool denial and the shared read-only scaffolding, and how to
# read its --output-format json event stream afterward.
#
# AgentCouncil is harness-agnostic and finds this class through
# AgentCouncil::Harnesses (lib/agent_council/harnesses.rb), by its NAME.
# Authentication and billing are left to Copilot: an agent uses whatever
# account, enterprise host, or BYOK provider `copilot` would at the user's
# terminal.

require_relative 'harness'

module AgentCouncil
  module Harnesses
    # env is Harness's default ({}): copilot needs no variables beyond
    # TMPDIR, which run_agent sets and copilot allows access to by default
    # unless --disallow-temp-dir is passed. model_label is also Harness's
    # default, reading --model from the command line.
    class CopilotHarness < Harness
      NAME = 'copilot'

      # Invocation for one agent. The substantive prompt is not part of
      # argv; copilot reads it from piped stdin when -p is omitted (its -p
      # flag requires an inline text argument rather than reading stdin).
      # provider is not passed: copilot takes none, so an entry's provider
      # only labels the agent.
      #
      # --deny-tool=write withholds built-in file-creating and file-editing
      # tools (such as apply_patch, create, and edit) and takes precedence
      # over allow rules, even COPILOT_ALLOW_ALL=true. --allow-tool=shell
      # pre-approves shell commands (matching ClaudeCodeHarness's Bash
      # allowlist) so non-interactive runs can inspect the repository
      # without approval refusals; only the scaffolding asks the model to
      # use shell read-only. MCP tools and URL fetches stay governed by
      # copilot's defaults and the user's config, and any refused tool call
      # is reported in warnings.
      def self.argv(_provider, model)
        [
          NAME,
          '--output-format', 'json',  # JSONL event stream on stdout
          '--no-auto-update',         # avoid background CLI self-updates across parallel agents
          '--no-color',               # disable ANSI escapes in output and stderr
          '--no-ask-user',            # disable interactive ask_user tool in non-interactive runs
          '--no-remote-export',       # do not export local analysis sessions to GitHub web/mobile
          '--allow-tool=shell',       # pre-approve shell for read-only investigation
          '--deny-tool=write',        # withhold file-editing tools (takes precedence over allow rules)
          '--model', model
        ]
      end

      # copilot has no --append-system-prompt flag, so the shared read-only
      # scaffolding is prepended to the user prompt piped on stdin.
      def self.stdin_data(prompt)
        "#{Harnesses.scaffold_text}\n\n#{prompt}"
      end

      # --- event stream reading ---

      # Events belonging to the top-level agent (excluding subagent events,
      # which carry a non-nil agentId).
      def self.top_level_events(jsonl)
        events(jsonl).select { |event| event['agentId'].nil? }
      end
      private_class_method :top_level_events

      # The agent's result event: the last one, which ends the stream. nil if
      # there is none, e.g. for an agent that was killed or failed at startup.
      def self.result_event(jsonl)
        last_event(jsonl, 'result')
      end
      private_class_method :result_event

      # The data hashes of the stream's top-level assistant.message events, in order.
      def self.assistant_messages(jsonl)
        top_level_events(jsonl).filter_map do |event|
          data = event['data'] if event['type'] == 'assistant.message'
          data if data.is_a?(Hash)
        end
      end

      # The final response: the last usable (non-commentary, nonblank, without
      # toolRequests) top-level assistant.message, for an agent whose stream
      # ended with a successful result event and no terminal session error
      # after that message. Earlier messages (phase: "commentary" or carrying
      # toolRequests) narrate tool use and must not be saved as a report if
      # the final turn produced no text.
      def self.final_response(jsonl)
        result = result_event(jsonl)
        return nil unless result
        return nil if nonzero_exit_code?(result)
        return nil if terminal_session_error(jsonl)

        assistant_messages(jsonl)
          .select { |msg| usable_assistant_message?(msg) }
          .map { |msg| msg['content'] }
          .last
      end

      def self.usable_assistant_message?(msg)
        msg.is_a?(Hash) &&
          msg['phase'] != 'commentary' &&
          Array(msg['toolRequests']).empty? &&
          !nonblank_text(msg['content']).nil?
      end
      private_class_method :usable_assistant_message?

      # Token usage: nil. Copilot CLI's --output-format json stream reports
      # only premiumRequests and durations on the result event and
      # outputTokens on assistant.message, with no input or cache token counts
      # and no USD cost. Returning nil avoids reporting misleading "0 in"
      # counts and keeps mixed-harness totals accurate.
      def self.usage(_jsonl)
        nil
      end

      # Why the agent produced no usable report, or nil.
      def self.error_message(jsonl)
        result = result_event(jsonl)
        return terminal_session_error(jsonl) || 'the stream has no result event' unless result

        if nonzero_exit_code?(result)
          return terminal_session_error(jsonl) || "copilot reported exitCode #{result['exitCode']}"
        end

        terminal_error = terminal_session_error(jsonl)
        return terminal_error if terminal_error

        'the agent gave no final message' unless final_response(jsonl)
      end

      def self.nonzero_exit_code?(result)
        result['exitCode'].is_a?(Integer) && result['exitCode'] != 0
      end
      private_class_method :nonzero_exit_code?

      # The message of a top-level session.error (or error) event that
      # appeared after the last usable (non-commentary, nonblank, without
      # toolRequests) assistant.message (or when there was none), or nil if
      # none did. When fallback is false, a message-less error event returns
      # nil instead of a synthetic reason so exit_detail can still fall back
      # to stderr.
      def self.terminal_session_error(jsonl, fallback: true)
        stream = top_level_events(jsonl)
        last_usable_idx = stream.rindex do |ev|
          ev['type'] == 'assistant.message' && usable_assistant_message?(ev['data'])
        end
        tail = last_usable_idx ? stream[(last_usable_idx + 1)..] : stream
        extract_error_message(tail, fallback: fallback)
      end
      private_class_method :terminal_session_error

      def self.extract_error_message(stream_events, fallback: true)
        event = stream_events.reverse_each.detect { |ev| %w[session.error error].include?(ev['type']) }
        return nil unless event

        data = event['data'].is_a?(Hash) ? event['data'] : {}
        message = nonblank_strings([data['message'], data['error'], event['message'], event['error']]).first
        message || (fallback ? 'the session failed and gave no reason' : nil)
      end
      private_class_method :extract_error_message

      # A plain (non-JSON) Error: line emitted on stdout when copilot fails
      # before starting the session (e.g. an unavailable --model).
      def self.plain_error_line(text)
        text.each_line.map(&:strip).find { |line| line.start_with?('Error:') }
      end
      private_class_method :plain_error_line

      # Why an agent that exited nonzero failed: a terminal stream
      # session.error with an explicit message if one was emitted (neither a
      # stale recovered error nor a message-less one may mask stderr), else
      # stderr's first line, else a plain Error: line on stdout, else a
      # message-less terminal session.error or result-level error, else
      # NO_ERROR_OUTPUT.
      def self.exit_detail(stdout, stderr)
        terminal_session_error(stdout, fallback: false) ||
          first_line(stderr) ||
          plain_error_line(stdout) ||
          terminal_session_error(stdout) ||
          (error_message(stdout) if result_event(stdout)) ||
          NO_ERROR_OUTPUT
      end

      # Maximum distinct refused calls named in a warning.
      MAX_LISTED_TOOLS = 5

      # Characters of a refused call's target a warning shows.
      MAX_TARGET_LENGTH = 80

      # The arguments keys that say what a refused call was for, in order of
      # preference: bash's command, file tools' path/file_path, search
      # pattern, or web-fetch url.
      TARGET_KEYS = %w[command path file_path pattern url].freeze

      # Warnings about an agent, succeeded or not: tool calls copilot refused
      # because a deny rule (--deny-tool=write or user config) blocked them
      # or because non-interactive mode could not prompt for approval,
      # reported as tool.execution_complete events with success: false and
      # error.code == "denied".
      def self.warnings(jsonl)
        denials = denied_calls(jsonl)
        return [] if denials.empty?

        calls = denials.uniq.map do |tool, target|
          target ? "#{tool} (#{shorten(target, MAX_TARGET_LENGTH)})" : tool
        end
        [listing("Copilot refused #{denials.size} tool call#{'s' unless denials.size == 1}",
          calls, MAX_LISTED_TOOLS)]
      end

      def self.denied_calls(jsonl)
        stream = events(jsonl)
        starts_by_id = {}
        stream.each do |event|
          next unless event['type'] == 'tool.execution_start' && event['data'].is_a?(Hash)

          id = nonblank_text(event['data']['toolCallId'])
          starts_by_id[id] = event['data'] if id
        end

        stream.filter_map do |event|
          next unless event['type'] == 'tool.execution_complete' && event['data'].is_a?(Hash)

          data = event['data']
          error = data['error']
          next unless data['success'] == false && error.is_a?(Hash) && error['code'] == 'denied'

          denied_call(starts_by_id[data['toolCallId']])
        end
      end
      private_class_method :denied_calls

      def self.denied_call(start_data)
        return ['unknown tool', nil] unless start_data.is_a?(Hash)

        tool = nonblank_text(start_data['toolName'])&.strip || 'unknown tool'
        args = start_data['arguments']
        target = nonblank_strings(TARGET_KEYS.map { |key| args[key] }).first if args.is_a?(Hash)
        target = target&.gsub(/\s+/, ' ')
        [tool, target]
      end
      private_class_method :denied_call
    end
  end
end
