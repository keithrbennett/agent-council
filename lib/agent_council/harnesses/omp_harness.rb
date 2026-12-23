# frozen_string_literal: true

# AgentCouncil::Harnesses::OmpHarness — all knowledge specific to the
# OhMyPi (omp) coding-agent harness: how to invoke the omp CLI for one
# agent, with its read and shell built-in tool allowlist and the shared
# scaffolding, and how to read omp's JSONL event stream afterward.
#
# AgentCouncil is harness-agnostic and finds this class through
# AgentCouncil::Harnesses (lib/agent_council/harnesses.rb), by its NAME.
# Authentication, billing, and approval mode are left to omp: an agent
# uses whatever credentials and effective omp settings (~/.omp/agent/config.yml
# merged with any project .omp/ or .claude/ settings) omp would use at the
# user's terminal.

require_relative 'harness'

module AgentCouncil
  module Harnesses
    # env and stdin_data are Harness's defaults: omp needs no variables
    # beyond TMPDIR and reads the prompt verbatim from stdin in -p mode.
    class OmpHarness < Harness
      NAME = 'omp'

      # Analysis toolset (omp's built-in tool names): --tools requests only
      # read, grep, glob, and bash, withholding all other built-ins unless
      # auto-added by enabled omp settings (such as memory, autolearn,
      # astGrep, or experimental context management — all off by default).
      # bash stays for read-only investigation governed by the scaffolding and
      # omp's effective approval settings. Extension, custom, and MCP tools
      # also remain governed by omp config (--no-tools is not passed because
      # it would drop MCP).
      TOOLS = %w[read grep glob bash].join(',')

      # Invocation for one agent. The substantive prompt is not part of argv;
      # it is piped to stdin (byte-identical for every analyst; the
      # consolidator gets its own). Provider and model are passed together as
      # provider/model (--provider is legacy in omp, and bare model names
      # trigger fuzzy matching).
      def self.argv(provider, model)
        [
          NAME,
          '-p',               # non-interactive: process prompt from stdin and exit
          '--mode', 'json',   # JSONL event stream on stdout
          '--allow-home',     # don't auto-chdir to a temp dir when run from ~
          '--no-session',     # ephemeral: no session state between agents
          '--no-title',       # disable auto-title generation
          '--no-lsp',         # avoid LSP server contention across parallel agents
          '--no-pty',         # non-interactive bash execution
          '--tools', TOOLS,
          '--model', "#{provider}/#{model}",
          '--append-system-prompt', Harnesses::SCAFFOLD_PATH
        ]
      end

      # "provider / model" from an agent's command line: --model gives both,
      # as provider/model (see argv). The model may itself contain a "/", so
      # only the first one separates them.
      def self.model_label(words)
        return super if flag_value(words, '--provider')

        model = flag_value(words, '--model')
        model&.include?('/') ? model.split('/', 2).join(' / ') : super
      end

      # --- event stream reading ---

      # The messages of an omp JSONL stream's message_end events with one of
      # the given roles, in order.
      def self.messages_with_role(jsonl, *roles)
        events(jsonl).filter_map do |event|
          message = event['message'] if event['type'] == 'message_end'
          message if message.is_a?(Hash) && roles.include?(message['role'])
        end
      end
      private_class_method :messages_with_role

      # Assistant messages from all message_end events in an omp JSONL stream,
      # in order.
      def self.assistant_messages(jsonl)
        messages_with_role(jsonl, 'assistant')
      end

      def self.response_text(message)
        Array(message['content'])
          .select { |block| block.is_a?(Hash) && block['type'] == 'text' }
          .map { |block| block['text'] }
          .grep(String)
          .join("\n")
      end
      private_class_method :response_text

      # The final assistant response: message_end holds the authoritative
      # final message of each turn; the last assistant message_end with
      # nonblank text is the report (earlier ones belong to tool-use turns).
      def self.final_response(jsonl)
        message = saved_message(assistant_messages(jsonl))
        message && response_text(message)
      end

      # The message final_response saves: the last one with nonblank text.
      def self.saved_message(messages)
        messages.reverse_each.detect { |m| nonblank_text(response_text(m)) }
      end
      private_class_method :saved_message

      # Our usage keys, each mapped to omp's name for it. omp normalizes usage
      # across providers (as pi does): input excludes cache reads and writes,
      # and output includes reasoningTokens.
      USAGE_KEYS = { 'input' => 'input', 'output' => 'output',
                     'cache_read' => 'cacheRead', 'cache_write' => 'cacheWrite' }.freeze

      # Token usage summed over all assistant messages and tool results, as
      # AgentCouncil expects it: integer 'input', 'output', 'cache_read', and
      # 'cache_write', plus 'cost' in US dollars when omp priced the usage.
      # nil when the stream reports no usage.
      def self.usage(jsonl)
        usages = messages_with_role(jsonl, 'assistant', 'toolResult').map { |m| m['usage'] }.grep(Hash)
        totals = USAGE_KEYS.transform_values { |key| usages.sum { |u| count(u[key]) } }
        usage_result(totals, usages.sum { |u| u['cost'].is_a?(Hash) ? count(u['cost']['total']) : 0 })
      end

      # Stop reasons meaning a message was cut off, cancelled, or failed, not
      # completed. error normally comes with an errorMessage, which is reported
      # instead; this catches one that is missing or blank.
      UNUSABLE_STOP_REASONS = %w[length aborted error].freeze

      # Why the agent produced no usable report, or nil. Two messages are
      # checked: the final one (an error in an earlier turn that a later turn
      # recovered from is not a failure, while an error on the last turn means
      # any earlier text is a partial fragment) and the one final_response
      # would save (a cut-off message must not be saved just because a
      # text-less message followed it). A non-blank string errorMessage on
      # either wins over a cut-off stopReason on the other.
      def self.error_message(jsonl)
        messages = assistant_messages(jsonl)
        candidates = [messages.last, saved_message(messages)].compact.uniq
        message = candidates.detect { |m| nonblank_text(m['errorMessage']) }
        return message['errorMessage'] if message

        message = candidates.detect { |m| UNUSABLE_STOP_REASONS.include?(m['stopReason']) }
        message && "stopped early (stopReason: #{message['stopReason']})"
      end

      # Why an agent that exited nonzero failed: a stream error if one was
      # emitted, else an error-level notice event (such as a max-cost stop),
      # else stderr's first line (e.g. unknown model or missing key).
      def self.exit_detail(stdout, stderr)
        error_message(stdout) || notice_error(stdout) || super
      end

      def self.notice_error(jsonl)
        event = events(jsonl).reverse_each.detect do |ev|
          ev['type'] == 'notice' && ev['level'] == 'error' &&
            nonblank_strings([ev['message'], ev['text']]).any?
        end
        event && nonblank_strings([event['message'], event['text']]).first
      end
      private_class_method :notice_error

      # Anchored pattern matching omp's headless approval and provider
      # safety-check refusal messages in toolResult errors (anchored so a
      # failing bash command quoting the phrase does not trigger a warning).
      APPROVAL_REFUSAL_PATTERN = Regexp.new(
        '\A(?:(?:Tool|Eval prelude) (?:"[^"]+" )?(?:requires approval|has pending provider safety checks)|' \
        'Changing settings requires user approval)' \
        '(?:,? but (?:this session has )?no interactive UI(?: (?:is )?available)?|' \
        ', which this channel cannot request)\b'
      )

      # Maximum distinct tool names listed in a refusal warning.
      MAX_WARNED_TOOLS = 5

      # Warnings about an agent: one for any tool calls omp refused because
      # approval or a provider safety check required interactive confirmation
      # in -p mode, with their count and up to MAX_WARNED_TOOLS tool names.
      def self.warnings(jsonl)
        tools = refused_tools(jsonl)
        return [] if tools.empty?

        calls = tools.size == 1 ? 'a tool call' : "#{tools.size} tool calls"
        unique = tools.uniq
        listed = unique.first(MAX_WARNED_TOOLS)
        listed += ["and #{unique.size - MAX_WARNED_TOOLS} more"] if unique.size > MAX_WARNED_TOOLS
        ["OhMyPi refused #{calls} for want of approval (#{listed.join(', ')})"]
      end

      def self.refused_tools(jsonl)
        messages_with_role(jsonl, 'toolResult').filter_map do |message|
          next unless message['isError'] == true &&
            APPROVAL_REFUSAL_PATTERN.match?(response_text(message).lstrip)

          nonblank_text(message['toolName'])&.strip || 'unknown tool'
        end
      end
      private_class_method :refused_tools
    end
  end
end
