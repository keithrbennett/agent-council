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
    # model_label is Harness's default, reading --model from the command line.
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
      # not passed: `muse exec`'s `--provider` selects a backend (`meta`, the
      # default; `echo`; or the experimental `local`), not a model vendor, so an
      # entry's provider only labels the agent.
      #
      # --no-session-log keeps runs ephemeral (no session event logs persisted
      # to disk), --disable-request-user-input withholds the interactive
      # user-input tool, and --disable-reminders disables reminder child agents
      # (whose tokens are not counted in run.usage). --disable-write is not
      # passed: with `muse` 1.4.28, Meta's backend rejects the
      # `muse-ember-1.0` and `muse-ember-1.1` models with "does not exist or
      # you lack access" when it is given (both run without it, and
      # `muse-spark-1.2`, `muse-spark-1.3`, and `muse-wonder-1.0` run with it;
      # checked 2026-12-09). Neither
      # --trust-workspace nor --disable-approval/--disable-sandbox/--yolo is
      # passed: workspace trust, approval policy, approval judge, and OS
      # sandboxing stay governed by the user's Muse Code configuration and
      # defaults, and any refused tool call is reported in warnings. Nor are
      # --disable-web-tools or --contributor-mode passed: web tools and
      # contributor mode also follow the user's Muse Code settings.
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
      # run_agent removes after the agent finishes). The prompt is scrubbed
      # of invalid UTF-8: `muse` 1.4.28 refuses such a file outright
      # ("failed to read --prompt-file ...: stream did not contain valid
      # UTF-8"), where the stdin-reading harnesses pass the bytes through.
      def self.prompt_argv(scratch_dir, prompt)
        path = File.join(scratch_dir, PROMPT_FILE)
        clean_prompt = String.new(prompt.to_s, encoding: Encoding::UTF_8).scrub
        File.write(path, "#{Harnesses.scaffold_text}\n\n#{clean_prompt}", encoding: Encoding::UTF_8)
        ['--prompt-file', path]
      end

      # MUSE_NO_AUTO_UPDATE=1 keeps the `muse` launcher from updating itself
      # and its binary in the background, which could otherwise start in one
      # agent while others are running, mid-council (as Copilot's
      # --no-auto-update does for it).
      def self.env(_scratch_dir)
        { 'MUSE_NO_AUTO_UPDATE' => '1' }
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

      # The agent's terminal run record (`run.terminal.completed`,
      # `run.terminal.failed`, `run.terminal.cancelled`, etc.) for the
      # top-level run, or nil if the stream has none (e.g. for an agent that
      # was killed or failed at startup). A child run's terminal record that
      # names the child's run is not taken for the agent's (see
      # top_level_events).
      def self.terminal_event(jsonl)
        top_level_events(jsonl).reverse_each.detect do |event|
          payload = payload_of(event)
          next unless payload

          event['payload_type'].to_s.start_with?('run.terminal.') || payload['kind'] == 'run_terminal'
        end&.fetch('payload', nil)
      end
      private_class_method :terminal_event

      # Whether an event marks a tool-execution boundary between assistant
      # turns: a `tool.result`, or a `task.lifecycle.*` record naming a
      # `tool.*` task kind (in observed streams, only
      # `task.lifecycle.proposed` carries one).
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

      # Events belonging to the top-level run: those whose run_stream.id is
      # the top-level run's, plus those without one (such as
      # `runtime.command.accepted`, and every event of minimal streams). The
      # top-level run is the one named by the first event that names a run:
      # `muse exec` starts it (`run.model.configured`, `run.lifecycle.started`)
      # before any child run, so a child's events, terminal, or usage record
      # that name the child's run, in whatever order they arrive, are not
      # taken for the agent's. (Every run record seen in live streams names
      # its run; a child's record that named none would be taken for one.)
      def self.top_level_events(jsonl)
        stream = events(jsonl)
        target_id = stream.lazy.filter_map { |event| run_stream_id(payload_of(event)) }.first
        return stream unless target_id

        stream.select do |event|
          event_run_id = run_stream_id(payload_of(event))
          event_run_id.nil? || event_run_id == target_id
        end
      end
      private_class_method :top_level_events

      # Top-level records whose payload_type matches any of types and whose
      # payload is a Hash.
      def self.records(jsonl, *types)
        top_level_events(jsonl).filter_map do |event|
          payload_of(event) if types.include?(event['payload_type'])
        end
      end
      private_class_method :records

      # The streamed text segments grouped by turn (separated by tool
      # boundaries), in order. Each entry is `{ 'text' => ... }`.
      def self.assistant_messages(jsonl)
        turns = []
        current = +''
        top_level_events(jsonl).each do |event|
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

      # The final response: for an agent whose top-level run has a completed
      # terminal event, the joined text of all `run.output.delta` events after
      # the last tool boundary. Muse's `run.terminal.completed` `payload['text']`
      # concatenates every turn's `run.output.delta` (including pre-tool
      # narration) without a separator, so taking only the post-tool deltas
      # avoids gluing narration onto the report and refuses to salvage narration
      # when the final turn produced no text. Falls back to `terminal['text']`
      # only when the stream contains no `run.output.delta` events with
      # non-whitespace text.
      def self.final_response(jsonl)
        terminal = terminal_event(jsonl)
        return nil unless terminal && terminal['terminal'] == 'completed'

        stream = top_level_events(jsonl)
        has_delta = stream.any? do |ev|
          next false unless ev['payload_type'] == 'run.output.delta'

          text = payload_of(ev)&.fetch('text', nil)
          text.is_a?(String) && !text.strip.empty?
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

      # Token usage as AgentCouncil expects it (see Harness), from the
      # top-level run's last `run.usage` record's `models` array. That record
      # leaves out child runs' tokens (`children_included: false`), and so
      # does this. Counts are read by OpenAI Responses API conventions:
      # `input_tokens` includes `cached_tokens`, so `cached_tokens` is
      # subtracted for uncached input (live Muse Code 1.4.28 council runs
      # bear this out: the uncached remainder stays positive alongside
      # millions of cached tokens), and `output_tokens` includes
      # `reasoning_tokens` (as live runs show: it is always the larger). Muse
      # reports neither cache writes nor USD cost. nil when the stream has no
      # usage or all counts are 0.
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

        "the run ended with status #{status} and gave no reason"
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

      # The line `muse` prints on stderr when signaled (observed with 1.4.28,
      # even under `--no-session-log`). `muse` then exits 128 + the signal's
      # number (143 for SIGTERM) instead of dying by the signal, so run_agent
      # can't tell it was signaled; exit_detail names the signal instead.
      SIGNAL_NOTICE = /\Areceived (SIG[A-Z0-9+]+); flushed session logs\z/

      # Why an agent that exited nonzero failed: an explicit reason from a
      # non-completed `run.terminal.*` record if one was emitted, else the first
      # primary (non-notice, non-secondary) line of stderr, else the first
      # secondary stderr line (`muse: login did not complete:`), else the
      # signal that stopped it (`stopped by SIGTERM`, from SIGNAL_NOTICE), else
      # any terminal-level error, else NO_ERROR_OUTPUT. Startup notices and
      # warnings are never surfaced as the failure reason (e.g. for a signaled
      # agent whose stderr holds only `--no-session-log` or workspace-trust
      # notices).
      def self.exit_detail(stdout, stderr)
        terminal = terminal_event(stdout)
        reason = terminal_reason(terminal) if terminal && terminal['terminal'] != 'completed'
        return reason if reason

        meaningful_stderr_line(stderr) ||
          stopping_signal(stderr) ||
          (error_message(stdout) if terminal) ||
          NO_ERROR_OUTPUT
      end

      # "stopped by SIGNAME" if stderr holds SIGNAL_NOTICE, else nil.
      def self.stopping_signal(stderr)
        stderr.lines.each do |line|
          match = SIGNAL_NOTICE.match(line.strip)
          return "stopped by #{match[1]}" if match
        end
        nil
      end
      private_class_method :stopping_signal

      def self.meaningful_stderr_line(stderr)
        lines = stderr.lines.map(&:strip).reject do |line|
          line.empty? || STARTUP_NOTICE.match?(line) || SIGNAL_NOTICE.match?(line)
        end
        lines.find { |line| !SECONDARY_STDERR_LINE.match?(line) } || lines.first
      end
      private_class_method :meaningful_stderr_line

      # Maximum entries listed in a warning: reasons, with the tools refused
      # for each (tools refused with no usable reason share one entry), or
      # tools that could not run.
      MAX_LISTED_CALLS = 5

      # Muse's statement, in a failed task's reason, that a tool call never
      # ran because its execution environment is broken and every later
      # call will fail the same way (seen with `muse` 1.4.28 when its shell
      # sandbox, bubblewrap, failed to start). Matched rather than the
      # reason's `environment failure` prefix, which `muse` also uses for
      # passing conditions (`environment failure: terminal process
      # running`).
      ENVIRONMENT_BROKEN = 'The execution environment is broken'

      # Longest reason quoted in a warning.
      MAX_REASON_LENGTH = 200

      # Warnings about an agent, succeeded or not:
      # - tool calls Muse refused because headless mode cannot prompt for
      #   approval or a policy blocked them, reported as
      #   `task.lifecycle.rejected` events for `tool.*` tasks, with Muse's
      #   reasons. The refused command can't be named: `muse` 1.4.28's
      #   stream has a call's command only in its output, and a refused
      #   call has none;
      # - tool calls that never ran because their environment was broken,
      #   reported as `task.lifecycle.failed` events for `tool.*` tasks whose
      #   reason contains ENVIRONMENT_BROKEN, with the first one's reason.
      #   The agent carries on without that tool, so its report may rest on
      #   less than it seems.
      # Child runs' calls are included: they are the agent's work too, and
      # can leave its report short of what it delegated.
      def self.warnings(jsonl)
        tasks = tool_tasks(jsonl, 'task.lifecycle.rejected', 'task.lifecycle.failed')
        denials = tasks.filter_map do |type, tool, ev|
          [tool, ev['reason']] if type == 'task.lifecycle.rejected'
        end
        failures = tasks.filter_map do |type, tool, ev|
          reason = ev['reason']
          next unless type == 'task.lifecycle.failed' && reason.is_a?(String)
          next unless reason.include?(ENVIRONMENT_BROKEN)

          [tool, reason]
        end
        warnings = []
        unless denials.empty?
          warnings << listing("Muse refused #{denials.size} tool call#{'s' unless denials.size == 1}",
            refusals_by_reason(denials), MAX_LISTED_CALLS)
        end
        unless failures.empty?
          tools = failures.map(&:first).uniq
          listed = listing("Muse could not run #{failures.size} tool call#{'s' unless failures.size == 1}",
            tools, MAX_LISTED_CALLS)
          warnings << "#{listed} (#{shorten(first_line(failures.first.last), MAX_REASON_LENGTH)})"
        end
        warnings
      end

      # Refused calls, given as [tool, reason] pairs, as a warning lists them:
      # for each distinct first line of a reason, the tools refused for it,
      # then that line, so a reason several tools share is printed once. Tools
      # refused with no usable reason are listed without one.
      def self.refusals_by_reason(denials)
        by_reason = denials.group_by { |_, reason| first_line(reason) if nonblank_text(reason) }
        by_reason.map do |reason, calls|
          tools = calls.map(&:first).uniq.join(', ')
          reason ? "#{tools} (#{shorten(reason, MAX_REASON_LENGTH)})" : tools
        end
      end
      private_class_method :refusals_by_reason

      # [payload type, tool name, lifecycle event] for each record of one of
      # lifecycle_types whose task was proposed as a `tool.*` task, matching
      # each to its proposal in the same run.
      def self.tool_tasks(jsonl, *lifecycle_types)
        stream = events(jsonl)
        # A record naming no run counts as the top-level run's, as in
        # top_level_events.
        top_id = stream.lazy.filter_map { |event| run_stream_id(payload_of(event)) }.first
        key = ->(event, id) { [run_stream_id(payload_of(event)) || top_id, id] }
        task_kinds = {}
        stream.each do |event|
          next unless event['payload_type'] == 'task.lifecycle.proposed'

          ev = lifecycle_event(event)
          next unless ev

          id = nonblank_text(ev['task_id'])
          kind = nonblank_text(ev['task_kind'])
          task_kinds[key.call(event, id)] = kind if id && kind
        end

        stream.filter_map do |event|
          next unless lifecycle_types.include?(event['payload_type'])

          ev = lifecycle_event(event)
          next unless ev

          id = nonblank_text(ev['task_id'])
          kind = task_kinds[key.call(event, id)]
          next unless kind&.start_with?('tool.')

          [event['payload_type'], normalize_tool_name(kind), ev]
        end
      end
      private_class_method :tool_tasks

      def self.normalize_tool_name(task_kind)
        cleaned = task_kind.to_s.sub(/\Atool\./, '').strip
        cleaned.empty? ? 'unknown tool' : cleaned
      end
      private_class_method :normalize_tool_name
    end
  end
end
