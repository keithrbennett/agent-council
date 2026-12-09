# frozen_string_literal: true

# AgentCouncil::Harnesses::MuseHarness — all knowledge specific to the
# Meta Muse Code CLI harness: how to invoke `muse exec` for one agent,
# with its headless flags and the shared read-only scaffolding,
# and how to read its `--json` event stream afterward.
#
# AgentCouncil is harness-agnostic and finds this class through
# AgentCouncil::Harnesses (lib/agent_council/harnesses.rb), by its NAME
# ('muse'). Authentication and billing are left to Muse Code: an agent uses
# whatever credentials (`muse login`, META_API_KEY, or ~/.config/muse/auth.json)
# `muse` would at the user's terminal.

require_relative 'harness'

module AgentCouncil
  module Harnesses
    # env is Harness's default ({}): muse needs no variables beyond TMPDIR,
    # which run_agent sets. model_label is also Harness's default, reading
    # --model from the command line.
    class MuseHarness < Harness
      NAME = 'muse'

      # The prompt file prompt_argv writes into scratch_dir: `muse exec` does
      # not read prompts from stdin (it reserves stdin for `--api-key-stdin`
      # and exits 2 with `missing prompt` if neither a prompt argument nor
      # `--prompt-file` is given).
      PROMPT_FILE = 'agent-council-prompt.md'

      # The `muse` launcher script execs a versioned binary (`muse-bin-<version>`),
      # so match both `muse` and `muse-bin-*` in `agent-council-ps`.
      def self.process_name?(basename)
        super || basename.start_with?('muse-bin-')
      end

      # Invocation for one agent. The substantive prompt is not part of argv;
      # prompt_argv writes it (with the shared read-only scaffolding prepended)
      # to a file in scratch_dir and passes `--prompt-file <path>`. provider is
      # not passed: `muse exec`'s `--provider` only selects `meta` vs `echo`
      # (defaulting to `meta`), so an entry's provider only labels the agent.
      #
      # --no-session-log keeps runs ephemeral (no session event logs persisted
      # to disk), --disable-request-user-input withholds the interactive
      # user-input tool, and --disable-reminders disables reminder child agents
      # (whose tokens are not counted in run.usage). --disable-write is not
      # passed: with `muse` 1.4.28 it causes Meta's backend to reject
      # `muse-ember-1.1` with "does not exist or you lack access". Neither
      # --trust-workspace nor --disable-approval/--disable-sandbox/--yolo is
      # passed: workspace trust, approval policy, approval judge, and OS
      # sandboxing stay governed by the user's Muse Code configuration and
      # defaults, and any refused tool call is reported in warnings.
      def self.argv(_provider, model)
        [
          NAME, 'exec',
          '--json',                        # JSONL event stream on stdout
          '--no-session-log',              # ephemeral: do not persist session event logs
          '--disable-request-user-input',  # withhold interactive request_user_input tool
          '--disable-reminders',           # disable reminder child agents
          '--model', model
        ]
      end

      # `muse exec` has no --append-system-prompt flag and does not read
      # prompts from stdin, so the shared read-only scaffolding is prepended to
      # the user prompt and written to a file inside scratch_dir (which
      # run_agent removes after the agent finishes).
      def self.prompt_argv(scratch_dir, prompt)
        path = File.join(scratch_dir, PROMPT_FILE)
        clean_prompt = String.new(prompt.to_s, encoding: Encoding::UTF_8).scrub
        File.write(path, "#{Harnesses.scaffold_text}\n\n#{clean_prompt}", encoding: Encoding::UTF_8)
        ['--prompt-file', path]
      end

      # `muse exec` reserves stdin for `--api-key-stdin`; nothing is piped.
      def self.stdin_data(_prompt)
        ''
      end

      # --- event stream reading ---

      # The payload Hash of an event, or nil if absent or not a Hash.
      def self.payload_of(event)
        payload = event['payload']
        payload if payload.is_a?(Hash)
      end
      private_class_method :payload_of

      # The nested `payload.event` Hash of a task lifecycle record, or nil.
      def self.lifecycle_event(event)
        ev = payload_of(event)&.fetch('event', nil)
        ev if ev.is_a?(Hash)
      end
      private_class_method :lifecycle_event

      # Records whose payload_type matches any of types and whose payload is a Hash.
      def self.records(jsonl, *types)
        events(jsonl).filter_map do |event|
          payload_of(event) if types.include?(event['payload_type'])
        end
      end
      private_class_method :records

      # The agent's terminal run record (`run.terminal.completed`,
      # `run.terminal.failed`, `run.terminal.cancelled`, etc.), or nil if the
      # stream has none (e.g. for an agent that was killed or failed at startup).
      def self.terminal_event(jsonl)
        events(jsonl).reverse_each.detect do |event|
          payload = payload_of(event)
          next unless payload

          event['payload_type'].to_s.start_with?('run.terminal.') || payload['kind'] == 'run_terminal'
        end&.fetch('payload', nil)
      end
      private_class_method :terminal_event

      # Whether an event marks a tool-execution boundary between assistant turns.
      def self.tool_boundary?(event)
        return true if event['payload_type'] == 'tool.result'
        return false unless event['payload_type'].to_s.start_with?('task.lifecycle.')

        task_kind = lifecycle_event(event)&.fetch('task_kind', nil)
        task_kind.is_a?(String) && task_kind.start_with?('tool.')
      end
      private_class_method :tool_boundary?

      # The run stream ID on a payload Hash, or nil if absent.
      def self.run_stream_id(payload)
        stream = payload.is_a?(Hash) ? payload['run_stream'] : nil
        id = stream.is_a?(Hash) ? stream['id'] : nil
        id if id.is_a?(String) && !id.empty?
      end
      private_class_method :run_stream_id

      # Events belonging to the top-level run (matching target_id, or events
      # without a run_stream.id when parsing minimal streams).
      def self.top_level_events(jsonl, target_id = nil)
        stream = events(jsonl)
        return stream unless target_id

        stream.select do |event|
          event_run_id = run_stream_id(payload_of(event))
          event_run_id.nil? || event_run_id == target_id
        end
      end
      private_class_method :top_level_events

      # The streamed text segments grouped by turn (separated by tool
      # boundaries), in order. Each entry is `{ 'text' => ... }`.
      def self.assistant_messages(jsonl)
        turns = []
        current = +''
        target_id = run_stream_id(terminal_event(jsonl))
        top_level_events(jsonl, target_id).each do |event|
          if tool_boundary?(event)
            unless current.empty?
              turns << { 'text' => current }
              current = +''
            end
          elsif event['payload_type'] == 'run.output.delta'
            text = payload_of(event)&.fetch('text', nil)
            current << text if text.is_a?(String)
          end
        end
        turns << { 'text' => current } unless current.empty?
        turns
      end

      # The final response: for an agent whose stream ended with a completed
      # terminal event, the joined text of all `run.output.delta` events after
      # the last tool boundary. Muse's `run.terminal.completed` `payload['text']`
      # concatenates every turn's `run.output.delta` (including pre-tool
      # narration) without a separator, so taking only the post-tool deltas
      # avoids gluing narration onto the report and refuses to salvage narration
      # when the final turn produced no text. Falls back to `terminal['text']`
      # only when the stream contains no non-empty `run.output.delta` events.
      def self.final_response(jsonl)
        terminal = terminal_event(jsonl)
        return nil unless terminal && terminal['terminal'] == 'completed'

        stream = top_level_events(jsonl, run_stream_id(terminal))
        has_delta = stream.any? do |ev|
          next false unless ev['payload_type'] == 'run.output.delta'

          text = payload_of(ev)&.fetch('text', nil)
          text.is_a?(String) && !text.empty?
        end
        return nonblank_text(terminal['text']) unless has_delta

        boundary_idx = stream.rindex { |ev| tool_boundary?(ev) }
        tail = boundary_idx ? stream[(boundary_idx + 1)..] : stream
        texts = tail.filter_map do |ev|
          text = payload_of(ev)&.fetch('text', nil) if ev['payload_type'] == 'run.output.delta'
          text if text.is_a?(String)
        end
        nonblank_text(texts.join)
      end

      # Token usage as AgentCouncil expects it (see Harness), from the last
      # `run.usage` record's `models` array. Muse follows OpenAI Responses API
      # conventions (observed with Muse Code 1.4.28): `input_tokens` includes
      # `cached_tokens`, so `cached_tokens` is subtracted for uncached input;
      # `output_tokens` includes `reasoning_tokens`. Muse reports neither cache
      # writes nor USD cost. nil when the stream has no usage or all counts are 0.
      def self.usage(jsonl)
        usage_payload = records(jsonl, 'run.usage').last
        models = usage_payload && usage_payload['models']
        return nil unless models.is_a?(Array) && !models.empty?

        entries = models.grep(Hash)
        return nil if entries.empty?

        totals = { 'input' => 0, 'output' => 0, 'cache_read' => 0, 'cache_write' => 0 }
        entries.each do |entry|
          cached = count(entry['cached_tokens'])
          totals['input'] += [count(entry['input_tokens']) - cached, 0].max
          totals['output'] += count(entry['output_tokens'])
          totals['cache_read'] += cached
        end
        usage_result(totals)
      end

      # Why the agent produced no usable report, or nil.
      def self.error_message(jsonl)
        terminal = terminal_event(jsonl)
        return 'the stream has no run.terminal event' unless terminal

        unless terminal['terminal'] == 'completed'
          return terminal_reason(terminal) || missing_reason(terminal)
        end

        'the agent gave no final message' unless final_response(jsonl)
      end

      def self.terminal_reason(terminal)
        nonblank_text(terminal['reason'])&.strip
      end
      private_class_method :terminal_reason

      def self.missing_reason(terminal)
        status = nonblank_text(terminal['terminal'])&.strip
        return 'the agent failed and gave no reason' if status.nil? || status == 'failed'

        "the run ended with #{status} and gave no reason"
      end
      private_class_method :missing_reason

      # Pure informational startup notices and non-fatal startup warnings Muse
      # emits on stderr (especially under `--no-session-log`, untrusted
      # workspaces, or when `AGENTS.md` supersedes `CLAUDE.md`); never surfaced
      # as a failure reason.
      STARTUP_NOTICE = Regexp.union(
        /\Amuse: (?:local session messaging disabled:|workspace root:|workspace trust:|system SSH )/,
        /\Amuse: (?:warning:|Agent delegation:)/,
        /\Atbh: failed to write model catalog cache:/
      )

      # Secondary stderr lines (such as login-flow failures) that are skipped
      # in favor of a more direct error line (e.g. `missing meta credentials:`)
      # when one exists, but still surfaced if no better line is present.
      SECONDARY_STDERR_LINE = /\Amuse: login did not complete:/

      # Why an agent that exited nonzero failed: an explicit reason from a
      # non-completed `run.terminal.*` record if one was emitted, else the first
      # primary (non-notice, non-secondary) line of stderr, else the first
      # secondary stderr line (`muse: login did not complete:`), else any
      # terminal-level error, else NO_ERROR_OUTPUT. Startup notices and warnings
      # are never surfaced as the failure reason (e.g. for a signaled agent
      # whose stderr holds only `--no-session-log` or workspace-trust notices).
      def self.exit_detail(stdout, stderr)
        terminal = terminal_event(stdout)
        reason = terminal_reason(terminal) if terminal && terminal['terminal'] != 'completed'
        return reason if reason

        meaningful_stderr_line(stderr) ||
          (error_message(stdout) if terminal) ||
          NO_ERROR_OUTPUT
      end

      def self.meaningful_stderr_line(stderr)
        lines = stderr.lines.map(&:strip).reject { |line| line.empty? || STARTUP_NOTICE.match?(line) }
        lines.find { |line| !SECONDARY_STDERR_LINE.match?(line) } || lines.first
      end
      private_class_method :meaningful_stderr_line

      # Maximum distinct refused tool names listed in a warning.
      MAX_LISTED_CALLS = 5

      # Warnings about an agent, succeeded or not: tool calls Muse refused
      # because headless mode cannot prompt for approval or a policy blocked
      # them, reported as `task.lifecycle.rejected` events for `tool.*` tasks.
      def self.warnings(jsonl)
        denials = denied_calls(jsonl)
        return [] if denials.empty?

        [listing("Muse refused #{denials.size} tool call#{'s' unless denials.size == 1}",
          denials.uniq, MAX_LISTED_CALLS)]
      end

      def self.denied_calls(jsonl)
        stream = events(jsonl)
        task_kinds = {}
        stream.each do |event|
          next unless event['payload_type'] == 'task.lifecycle.proposed'

          ev = lifecycle_event(event)
          next unless ev

          id = nonblank_text(ev['task_id'])
          kind = nonblank_text(ev['task_kind'])
          task_kinds[id] = kind if id && kind
        end

        stream.filter_map do |event|
          next unless event['payload_type'] == 'task.lifecycle.rejected'

          ev = lifecycle_event(event)
          next unless ev

          id = nonblank_text(ev['task_id'])
          kind = task_kinds[id]
          next unless kind&.start_with?('tool.')

          normalize_tool_name(kind)
        end
      end
      private_class_method :denied_calls

      def self.normalize_tool_name(task_kind)
        cleaned = task_kind.to_s.sub(/\Atool\./, '').strip
        cleaned.empty? ? 'unknown tool' : cleaned
      end
      private_class_method :normalize_tool_name
    end
  end
end
