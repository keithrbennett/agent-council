# frozen_string_literal: true

# AgentCouncil — harness-agnostic orchestration: naming, run-directory
# layout, per-agent subprocess execution, and the CLI entry point.
# Harness-specific behavior lives under AgentCouncil::Harnesses (e.g.
# AgentCouncil::Harnesses::PiHarness), looked up per agent from its config
# entry's 'harness' key with Harnesses.class_for. A harness's
# usage(stdout) returns token counts in the shape documented on
# Harnesses::Harness.usage, or nil when the harness reports none.

require 'json'
require 'yaml'
# Psych requires stringio lazily, on first emit. On JRuby, worker threads
# emitting front matter at once can then see a half-loaded StringIO
# (ArgumentError from StringIO.new), so load it before any threads start.
require 'stringio'
require 'open3'
require 'fileutils'
require 'tmpdir'
require 'optparse'
require 'shellwords'

require_relative 'agent_council/version'
require_relative 'agent_council/platform'
require_relative 'agent_council/harnesses'
require_relative 'agent_council/worker_pool'
require_relative 'agent_council/progress_printer'
require_relative 'agent_council/safe_stdout'
require_relative 'agent_council/plain_line'

module AgentCouncil
  # Runtime data files (prompt templates) ship inside lib/, resolved
  # relative to this file, so the gem is self-contained: what gets loaded at runtime never depends on which
  # files happen to survive the gemspec's file list. PROJECT_ROOT remains
  # only for locating documentation and examples (the local paths in help
  # text, and what --gem-dir prints), not for runtime data.
  PROJECT_ROOT = File.expand_path('..', __dir__)
  # Matches the gemspec's homepage (a spec checks).
  PROJECT_URL = 'https://github.com/keithrbennett/agent-council'
  EXAMPLES_DIR = File.join(PROJECT_ROOT, 'examples')
  TEMPLATES_DIR = File.join(__dir__, 'agent_council', 'templates')
  CONSOLIDATE_PROMPT_PATH = File.join(TEMPLATES_DIR, 'consolidate_prompt.md')
  ANALYST_FORMAT_PATH = File.join(TEMPLATES_DIR, 'analyst_format.md')

  # After Ctrl-C, how long agents get to exit after SIGTERM before they're
  # killed (see WorkerPool).
  INTERRUPT_GRACE_SECONDS = 5

  # All text read or captured (prompts, templates, reports, harness output)
  # is UTF-8, whatever the locale's default external encoding (US-ASCII
  # under LANG=C or with LANG unset).
  ENCODING = Encoding::UTF_8

  # By default, reports go under the current working directory — i.e.
  # alongside the repository being analyzed — so the tool can be run from
  # any project. The name says which tool wrote them, since they land in
  # someone else's tree.
  DEFAULT_REPORTS_DIR_NAME = 'agent-council-reports'

  # The reports root: the --output-dir value if given (relative paths
  # resolve against the cwd), else ./agent-council-reports.
  module_function def reports_dir(explicit = nil)
    File.expand_path(explicit || DEFAULT_REPORTS_DIR_NAME)
  end

  # Config file names picked up when no CONFIG_FILE argument is given: a
  # visible per-project file in the current working directory, and a hidden
  # (dotfile) per-user file in the home directory.
  CWD_CONFIG_NAME = 'agent-council.yml'
  HOME_CONFIG_NAME = '.agent-council.yml'

  # Shell-style arguments from the environment, inserted before ARGV.
  ENV_OPTS_VAR = 'AGENT_COUNCIL_OPTS'

  # Shell variable referenced in proposed SINGLE-AGENT REVIEW follow-up
  # commands (user-defined path to a single-agent config file).
  ENV_SINGLE_CONFIG_VAR = 'AGENT_COUNCIL_SINGLE_CONFIG'

  # The explicit CONFIG_FILE argument if given, else ./agent-council.yml if
  # it exists, else ~/.agent-council.yml if it exists; nil when none apply.
  # Only the cwd is checked (no upward walk).
  module_function def resolve_config_path(explicit)
    return explicit if explicit

    candidates = [File.join(Dir.pwd, CWD_CONFIG_NAME)]
    begin
      home = Dir.home
      candidates << File.join(home, HOME_CONFIG_NAME) unless home.empty?
    rescue ArgumentError
      # No resolvable home directory; only the cwd candidate applies.
    end
    candidates.find { |path| File.file?(path) }
  end

  # An absolute path with the home directory abbreviated to ~, for recording
  # where an input came from without putting the username in shared reports.
  # Invalid UTF-8 bytes are scrubbed so the result is always safe for YAML.
  module_function def display_source_path(path)
    path = String.new(File.expand_path(path), encoding: ENCODING).scrub
    home = begin
      String.new(File.expand_path(Dir.home), encoding: ENCODING).scrub
    rescue ArgumentError
      nil
    end
    return path if home.nil? || home.empty? || home == File::SEPARATOR
    return '~' if path == home

    path.start_with?(home + File::SEPARATOR) ? "~#{path.delete_prefix(home)}" : path
  end

  # Make an identifier safe for a filename component.
  module_function def sanitize(part)
    part.to_s.gsub(/[^A-Za-z0-9._-]+/, '-').gsub(/\A[-.]+|[-.]+\z/, '')
  end

  # Meaningful query slug, derived from the prompt file name. The extension
  # and then a trailing -prompt or _prompt (in any case) are stripped.
  module_function def query_slug(prompt_path)
    name = File.basename(prompt_path, File.extname(prompt_path)).sub(/[-_]prompt\z/i, '')
    slug = sanitize(name).downcase
    slug.empty? ? 'prompt' : slug
  end

  # <run_stamp>_<query-slug>[_<index>]_<harness>_<provider>_<model>.md — the
  # full timestamp and slug live in the filename so reports stay
  # self-describing when copied out of the reports tree. index (an agent's
  # 1-based position in the config's agent list) disambiguates repeated
  # provider/model entries — e.g. the same model configured twice for two
  # independent analyses — without depending on it being unique. It sits
  # before the harness so that, with more than one harness, filenames sort
  # in config/agent order first, rather than grouping by harness.
  # agent: its config entry.
  module_function def report_filename(file_prefix, agent, index: nil)
    parts = [file_prefix]
    parts << format('%02d', index) if index
    parts << Harnesses.name_of(agent)
    parts += [sanitize(agent['provider']), sanitize(agent['model'])]
    "#{parts.join('_')}.md"
  end

  # The variables set for an agent's process: the scratch dir as its
  # TMPDIR, which the scaffolding tells agents to use, and whatever its
  # harness adds (see Harnesses::Harness.env).
  module_function def agent_env(scratch_dir, harness)
    harness.env(scratch_dir).merge('TMPDIR' => scratch_dir)
  end

  # Returns [label, ok, detail, usage, warnings]; never raises. detail is
  # the report's filename on success, the error otherwise. usage is the
  # agent's token usage (see Harnesses::Harness.usage), or nil; failed
  # agents report it too, since their tokens were still spent. warnings:
  # the harness's warnings about the agent (see run_warnings), failed or
  # not, since what the harness kept the agent from doing may be why it
  # failed; empty if the harness never ran. Returned, not printed, since
  # this runs in a worker thread.
  # index: the agent's 1-based position in the config's agent list, used to
  # disambiguate repeated provider/model entries in the filename and label;
  # filename: overrides the output name; meta: becomes YAML front matter,
  # which identifies the report; what was measured about the agent (duration
  # and usage) goes in run.json instead (see write_run_file);
  # header: markdown prepended to the report body (or a callable receiving
  # the agent's fields, 'duration' (HH:MM:SS), 'usage', and any 'warnings',
  # and returning it). If the response begins
  # with an H1 of its own, it is dropped: the header leads the body (and
  # carries the title, in consolidated reports).
  # pool: the WorkerPool to spawn the agent through, so Ctrl-C can stop it
  # (and its #collect can report the agent's pid, tagged with its label);
  # without one it's spawned untracked.
  # on_command: optional callable notified with a command_entry hash right
  # after argv and env are built and before the subprocess is spawned (when
  # running in a pool, callers pass pool.method(:report_command) so the
  # main thread writes commands.json).
  module_function def run_agent(agent, prompt, run_dir, file_prefix, index: nil, filename: nil, meta: {},
    header: nil, pool: nil, on_command: nil)
    command_reported = false
    harness_name = agent['harness'] if agent.is_a?(Hash)
    provider = agent['provider'] if agent.is_a?(Hash)
    model = agent['model'] if agent.is_a?(Hash)
    label = agent_label(harness_name, provider, model, index)
    # Config entries are validated at startup; this guards direct callers.
    if (error = entry_error(agent))
      detail = "config entry #{error}"
      if on_command
        command_reported = true
        on_command.call(command_entry(agent, nil, nil,
          index: index, consolidated_at: meta['consolidated_at'], error: detail))
      end
      return [label, false, detail, nil, []]
    end

    # Removed in the ensure below rather than via Dir.mktmpdir's block form,
    # with errors ignored: a child that is still exiting (e.g. one just
    # killed after the Ctrl-C grace period) can still be writing here
    # (node's compile cache, say). That must not surface as an error.
    harness = Harnesses.class_for(agent)
    scratch_dir = Dir.mktmpdir('agent-council-')
    argv = harness.argv(provider, model) + harness.prompt_argv(scratch_dir, prompt)
    env = agent_env(scratch_dir, harness)
    if on_command
      command_reported = true
      on_command.call(command_entry(agent, argv, env,
        index: index, consolidated_at: meta['consolidated_at']))
    end
    stdin = harness.stdin_data(prompt)
    (stdout, stderr, status), elapsed = timed do
      if pool
        pool.capture3(env, *argv, stdin_data: stdin, tag: label)
      else
        Open3.capture3(env, *argv, stdin_data: stdin)
      end
    end
    # Harness output is UTF-8. WorkerPool#capture3 already returns it as such,
    # but Open3.capture3 (used without a pool) returns the locale's encoding.
    stdout, stderr = [stdout, stderr].map { |output| String.new(output, encoding: ENCODING) }
    # Invalid bytes become U+FFFD, so they can't make the harness's parsing
    # raise: for stderr, a failure would go unexplained; for stdout, a
    # failure's reason or an agent's warnings would be lost.
    stdout, stderr = [stdout, stderr].map(&:scrub)
    duration = format_duration(elapsed)
    usage = harness.usage(stdout)
    # Read before the report is written, so its byline can show them (and
    # so the consolidator, which reads the report, learns of them).
    warnings = run_warnings(harness, stdout)

    unless status.success?
      detail = failure_reason(harness.exit_detail(stdout, stderr))
      # A signal is reason enough; "no error output" would add nothing.
      detail = nil if status.signaled? && detail == Harnesses::Harness::NO_ERROR_OUTPUT
      reason = [exit_description(status), detail]
      return [label, false, "#{harness::NAME} #{reason.compact.join(': ')}", usage, warnings]
    end

    error = harness.error_message(stdout)
    if error
      summary = failure_reason(error)
      return [label, false, "#{harness::NAME} exited 0 but the agent failed: #{summary}", usage, warnings]
    end

    text = harness.final_response(stdout)
    if text.nil? || text.strip.empty?
      detail =
        if harness.assistant_messages(stdout).any?
          'final assistant message had no text content (model may have answered in reasoning only)'
        else
          "no assistant message in #{harness::NAME} event stream"
        end
      return [label, false, "#{harness::NAME} exited 0 but #{detail}", usage, warnings]
    end

    filename ||= report_filename(file_prefix, agent, index: index)
    run_fields = { 'duration' => duration, 'usage' => usage, 'warnings' => warnings.empty? ? nil : warnings }
      .compact
    if header
      header = header.call(run_fields) if header.respond_to?(:call)
      text = text.sub(/\A\s*#(?!#).+\n+/, '')
      text = "#{header}\n#{text}"
    end
    content = with_front_matter(meta.merge('harness' => Harnesses.name_of(agent),
      'provider' => provider,
      'model'    => model), text)
    # Exclusive create ('x'): never replaces a report, e.g. one written by
    # a concurrent --consolidate with the same model; that is a failure.
    File.write(File.join(run_dir, filename), content, mode: 'wx')
    [label, true, filename, usage, warnings]
  rescue => e
    detail = failure_reason("#{e.class}: #{e.message}")
    if on_command && !command_reported
      on_command.call(command_entry(agent, nil, nil,
        index: index, consolidated_at: meta['consolidated_at'], error: detail))
    end
    [label, false, detail, usage, Array(warnings)]
  ensure
    FileUtils.rm_rf(scratch_dir) if scratch_dir
  end

  # The harness's warnings about an agent: what the harness kept it
  # from doing, or errors it hit without failing (see
  # ClaudeCodeHarness.warnings, CodexHarness.warnings,
  # OpenCodeHarness.warnings, AntigravityHarness.warnings,
  # OmpHarness.warnings, CopilotHarness.warnings,
  # CursorHarness.warnings, and MuseHarness.warnings), which a report
  # may lack, or which may be why the agent failed. Advisory only: failing to read them must not
  # fail an agent whose report is saved, so that becomes a warning too.
  # Each is a plain_line, so wherever it goes (console, report, run.json,
  # and so anything that prints run.json's values) it can't carry a
  # terminal escape from a command the model wrote.
  module_function def run_warnings(harness, stdout)
    # An Array, by the harness contract; nil tolerated.
    Array(harness.warnings(stdout)).map { |warning| plain_line(warning) }
  rescue => e
    [plain_line("could not read the agent's warnings (#{e.class}: #{e.message})")]
  end

  # A harness's reason for a failure, as run_agent reports it: a
  # plain_line, since it can quote the model or the CLI, cut to 300
  # characters plus "..." so it doesn't swamp the finish line, the Errors
  # list, or the consolidation prompt; Harnesses::Harness::NO_ERROR_OUTPUT if
  # nothing is left.
  module_function def failure_reason(text)
    reason = plain_line(text)
    return Harnesses::Harness::NO_ERROR_OUTPUT if reason.empty?

    reason.length > 300 ? "#{reason[0, 300]}..." : reason
  end

  # Lines showing an agent's warnings under its finish line or result table.
  module_function def warning_lines(warnings)
    Array(warnings).map { |warning| "      Warning: #{plain_line(warning)}" }
  end

  # Creates a new run dir in day_dir and returns its name: base, or base-2,
  # base-3, ... if that is taken. Dir.mkdir fails if the dir exists, so the
  # claim is atomic: runs started in the same second (or whose local time
  # repeats, e.g. when clocks fall back) never share a dir.
  module_function def claim_run_dir(day_dir, base)
    FileUtils.mkdir_p(day_dir)
    (1..).each do |n|
      name = n == 1 ? base : "#{base}-#{n}"
      Dir.mkdir(File.join(day_dir, name))
      return name
    rescue Errno::EEXIST
      next
    end
  end

  # The run dir's subdir holding the analysts' reports.
  REVIEWS_DIR_NAME = 'reviews'

  # A run's analyst reports as [source_label, body, fields] triples, sorted
  # by filename; fields is the report's front matter. The dir is the run's
  # reviews/ subdir; harness/provider/model labels come from the YAML front
  # matter run_agent writes — not from filename parsing. Files without
  # parseable front matter naming a provider and model are not ours and are
  # skipped.
  module_function def collect_reports(reviews_dir)
    # base: keeps reviews_dir from being read as a pattern, so a path with
    # glob characters (e.g. "[") still finds its reports.
    Dir.glob('*.md', base: reviews_dir).filter_map do |name|
      fields, body = parse_front_matter(File.read(File.join(reviews_dir, name), encoding: ENCODING))
      next unless fields && fields['provider'] && fields['model']

      [agent_descriptor(fields, fields['agent_index']), body, fields]
    end
  end

  # --- report front matter ---

  # A report's YAML front matter block, with the YAML itself captured, and
  # the blank line after it, if any.
  FRONT_MATTER_REGEX = /\A---\n(.+?)\n---\n\n?/m

  module_function def with_front_matter(fields, body)
    header = YAML.dump(fields.transform_keys(&:to_s)).delete_prefix("---\n").chomp
    # Documented format: ISO 8601 timestamps, with or without a UTC offset,
    # are unquoted (parse as Time).
    iso = /\d{4}-\d\d-\d\dT[\d:]+(?:Z|[+-]\d\d:\d\d)?/
    header = header.gsub(/^(timestamp|consolidated_at): ['"](#{iso})['"]$/, '\\1: \\2')
    <<~TEXT
      ---
      #{header}
      ---

      #{body}
    TEXT
  end

  # [fields, body] from a report file, or [nil, nil] if it has no YAML
  # front matter block (or the block cannot be safe-loaded).
  module_function def parse_front_matter(text)
    match = text.match(FRONT_MATTER_REGEX)
    return [nil, nil] unless match

    fields =
      begin
        YAML.safe_load(match[1], permitted_classes: [Time])
      rescue Psych::Exception
        nil
      end
    return [nil, nil] unless fields.is_a?(Hash)

    [fields, match.post_match]
  end

  # The substantive prompt for each analyst harness (piped verbatim unless the
  # harness overrides stdin_data): the user's prompt, less one trailing
  # newline, then a blank line and the report-format addendum.
  module_function def compose_analyst_prompt(prompt, addendum)
    "#{prompt.chomp}\n\n#{addendum}"
  end

  # An agent's label: "#<index> <harness> / <provider> / <model>", or
  # without the index when there is none (the consolidator). It identifies
  # the agent, unpadded, everywhere: report sources, the findings legend,
  # consolidation prompts, run.json, and missing_agents' matching of
  # reports. The console shows it too, but in the startup list, the start
  # and finish lines, and the result table it shows analysts' labels
  # padded so that their parts line up (see aligned_labels, which keys
  # them by this one).
  module_function def agent_label(harness, provider, model, index = nil)
    plain = "#{harness} / #{provider} / #{model}"
    index ? "##{index} #{plain}" : plain
  end

  # Analysts' labels as shown on the console, padded so that their agent
  # numbers, harnesses, providers, and models line up in the startup list,
  # the start and finish lines, and the result table. Display only: reports,
  # run.json, and the consolidator keep the unpadded labels. Padded by
  # characters, not display width (see display_width): harness and provider
  # names are ASCII in practice, and the model, which may not be, is last
  # and unpadded.
  #
  # agents: the config's analyst entries, in order (agent #1 first),
  # already validated (see entry_error), so that each gives its harness,
  # provider, and model as strings.
  # Returns a Hash with one entry per agent, in the same order: the key is
  # its unpadded agent_label, as run_agent reports it, and the value is
  # the padded label to print in its place ({} for no agents). E.g.:
  #
  #   {
  #     '#1 muse / meta / muse-ember-1.1'   => '#1 muse / meta     / muse-ember-1.1',
  #     '#2 pi / deepseek / deepseek-flash' => '#2 pi   / deepseek / deepseek-flash'
  #   }
  module_function def aligned_labels(agents)
    return {} if agents.empty?

    # A table with one row per agent, holding the four strings its label is
    # made of, so that each column can be measured: [agent number, harness,
    # provider, model], e.g. ['#1', 'muse', 'meta', 'muse-ember-1.1'].
    rows = agents.each_with_index.map do |agent, i|
      harness, provider, model = agent.values_at('harness', 'provider', 'model')
      ["##{i + 1}", harness, provider, model]
    end

    # One template for all the labels, from each column's widest value:
    # agent numbers right-aligned, harnesses and providers left-aligned,
    # models as they are (e.g. "%2s %-4s / %-8s / %s").
    widths = rows.transpose.map { |column| column.map(&:length).max }
    template = "%#{widths[0]}s %-#{widths[1]}s / %-#{widths[2]}s / %s"
    rows.each.with_index(1).to_h do |(number, harness, provider, model), index|
      plain = agent_label(harness, provider, model, index)          # "#1 muse / meta / muse-ember-1.1"
      aligned = format(template, number, harness, provider, model)  # "#1 muse / meta     / muse-ember-1.1"
      [plain, aligned]
    end
  end

  # The consolidator's substantive prompt: the instructions template, the
  # original prompt every analyst answered, all reports with their source
  # labels, and the agents without a report, as [label, reason] pairs;
  # the consolidator can't otherwise know about those.
  module_function def consolidation_prompt(original_prompt, reports, failures = [])
    template = File.read(CONSOLIDATE_PROMPT_PATH, encoding: ENCODING)
    body = reports.map do |label, text, _fields|
      "## Report from #{label}\n\n#{text}"
    end.join("\n\n---\n\n")
    failed = failures.map do |label, reason|
      "- #{label}: #{plain_line(reason)}"
    end
    failed = failures.empty? ? 'None.' : failed.join("\n")
    <<~MARKDOWN
      #{template}

      ---

      # Original prompt (given identically to every analyst)

      #{original_prompt}

      ---

      # Analyst reports

      #{body}

      ---

      # Agents without a report

      #{failed}
    MARKDOWN
  end

  # The consolidator's output filename; lives at the top level of the run
  # dir, and stays self-describing when copied out of the tree.
  # part: 'findings' or 'meta' for the files a consolidated report is split
  # into (see split_consolidated_report); none for the report as written.
  # consolidator: its config entry.
  module_function def consolidated_filename(file_prefix, consolidator, part = nil)
    suffix = part ? "_#{part}" : ''
    names = consolidator.values_at('provider', 'model').map { |name| sanitize(name) }
    "#{file_prefix}_consolidated_#{[Harnesses.name_of(consolidator), *names].join('_')}#{suffix}.md"
  end

  # The line the consolidator is asked to write between its findings and
  # the sections describing the consultation (see consolidate_prompt.md).
  CONSOLIDATED_META_MARKER = '=== META ==='

  # Optional marker at the end of a consolidated report introducing a
  # ready-to-use follow-up review prompt (see consolidate_prompt.md).
  CONSOLIDATED_NEXT_PROMPT_MARKER = '=== NEXT PROMPT ==='

  # Default filename in the run dir for an extracted follow-up review prompt.
  RECOMMENDED_NEXT_PROMPT_NAME = 'recommended-next-prompt.md'

  # [[findings, meta], nil] if text can be split on its marker line, else
  # [nil, why]: a split that can't be trusted isn't made. The marker must occur once, with text on both sides and the
  # Agent Consultants heading opening the second (the template puts that
  # section first), and not inside a code fence, so that a marker the
  # findings quote is not taken for the real one.
  module_function def consolidated_split(text)
    parts = text.split(/^#{Regexp.escape(CONSOLIDATED_META_MARKER)}[ \t\r]*$\n?/, -1)
    line = "#{CONSOLIDATED_META_MARKER} line"
    return [nil, "it has no #{line}"] if parts.size == 1
    return [nil, "it has more than one #{line}"] if parts.size > 2
    return [nil, "there is no text on one side of the #{line}"] if parts.any? { |part| part.strip.empty? }
    unless parts.last.match?(/\A\s*## Agent Consultants/i)
      return [nil, "the #{line} is not followed by an Agent Consultants section"]
    end
    return [nil, "the #{line} is inside a code fence"] if inside_code_fence?(parts.first)

    [parts, nil]
  end

  # Splits an optional === NEXT PROMPT === section off the end of meta.
  # Returns [meta, next_prompt, warning]:
  # - [meta, nil, nil] when the marker is absent.
  # - [cleaned_meta, prompt_text, nil] when the marker occurs once outside a
  #   code fence, in the Agent performance section (no later #/## heading
  #   intervening), with non-empty text on both sides.
  # - [meta, nil, reason] when the marker is repeated, indented too far, inside
  #   a code fence, not in an Agent performance section, or missing text on
  #   either side, leaving meta intact so the caller can warn without aborting
  #   the findings/meta split.
  module_function def extract_next_prompt(meta)
    escaped = Regexp.escape(CONSOLIDATED_NEXT_PROMPT_MARKER)
    pattern = /\A {0,3}#{escaped}[ \t\r]*\z/
    indented_pattern = /\A[ \t]+#{escaped}[ \t\r]*\z/
    markers = []
    indented_marker = false
    each_unfenced_line(meta) do |line, offset|
      stripped = line.chomp
      if stripped.match?(pattern)
        markers << [offset, line.length]
      elsif stripped.match?(indented_pattern)
        indented_marker = true
      end
    end

    line = "#{CONSOLIDATED_NEXT_PROMPT_MARKER} line"
    if markers.empty?
      return [meta, nil, "the #{line} is indented too far"] if indented_marker
      return [meta, nil, "the #{line} is inside a code fence"] if meta.match?(/^[ \t]*#{escaped}[ \t\r]*$/)

      return [meta, nil, nil]
    end
    return [meta, nil, "it has more than one #{line}"] if markers.size > 1

    offset, length = markers.first
    before = meta[0, offset]
    after = meta[(offset + length)..]
    if before.strip.empty? || after.strip.empty?
      return [meta, nil, "there is no text on one side of the #{line}"]
    end
    unless ends_in_section?(before, 'Agent performance')
      return [meta, nil, "the #{line} is not preceded by an Agent performance section"]
    end

    cleaned_meta = before.sub(/[ \t\r\n]*\z/, "\n")
    prompt_text = after.lstrip.sub(/[ \t\r\n]*\z/, "\n")
    [cleaned_meta, prompt_text, nil]
  end

  # True if the last top-level (# or ##) heading in text outside fenced code
  # blocks is a level-2 heading matching heading (allowing 0-3 leading spaces
  # per CommonMark; ### subheadings and #/## #<digit> per-agent headings inside
  # the section do not reset it).
  module_function def ends_in_section?(text, heading)
    last_heading = nil
    each_unfenced_line(text) do |line|
      next unless line.match?(/\A {0,3}##?[ \t]+/)
      next if line.match?(/\A {0,3}##?[ \t]+#\d+\b/)

      last_heading = line
    end
    last_heading&.match?(/\A {0,3}##[ \t]+#{Regexp.escape(heading)}\b/i) || false
  end

  # True if text contains marker on its own line (allowing any leading spaces
  # or tabs) outside a fenced code block.
  module_function def contains_marker?(text, marker)
    pattern = /\A[ \t]*#{Regexp.escape(marker)}[ \t\r]*\z/
    each_unfenced_line(text) do |line|
      return true if line.chomp.match?(pattern)
    end
    false
  end

  # Filename for an extracted follow-up review prompt in run_dir:
  # recommended-next-prompt.md, unless that name belongs to a protected run
  # file (e.g. a previous recommended-next-prompt.md passed back into a
  # consolidated run, or the config copy), matched case-insensitively for
  # macOS/Windows filesystems, in which case recommended-next-prompt-2.md
  # (-3, ...).
  module_function def recommended_next_prompt_filename(protected_names = [])
    protected = protected_names.map(&:downcase)
    return RECOMMENDED_NEXT_PROMPT_NAME unless protected.include?(RECOMMENDED_NEXT_PROMPT_NAME.downcase)

    ext = File.extname(RECOMMENDED_NEXT_PROMPT_NAME)
    base = File.basename(RECOMMENDED_NEXT_PROMPT_NAME, ext)
    (2..).each do |n|
      candidate = "#{base}-#{n}#{ext}"
      return candidate unless protected.include?(candidate.downcase)
    end
  end

  # Parses the closing "## Recommended further review: <VERDICT>" heading in
  # findings (outside fenced code blocks, as the last top-level #/## heading,
  # ignoring per-agent #<digit> headings) and returns :none, :single, :full,
  # or nil when absent or unrecognized.
  module_function def recommended_review_verdict(findings)
    last_heading = nil
    each_unfenced_line(findings) do |line|
      next unless line.match?(/\A {0,3}##?[ \t]+/)
      next if line.match?(/\A {0,3}##?[ \t]+#\d+\b/)

      last_heading = line.chomp
    end
    return nil unless last_heading

    match = last_heading.match(
      /\A {0,3}##[ \t]+Recommended further review:[ \t]*(.+?)(?:[ \t]+#+)?[ \t\r]*\z/i
    )
    return nil unless match

    verdict = match[1].strip.gsub(/\A[`*_]+|[`*_.:;!]+\z/, '').strip.gsub(/\s+/, ' ').upcase
    case verdict
    when 'NONE' then :none
    when 'SINGLE-AGENT REVIEW', 'SINGLE AGENT REVIEW' then :single
    when 'FULL AGENT COUNCIL REVIEW' then :full
    end
  end

  # Coerces a non-blank valid path String to UTF-8, or returns nil when value
  # is missing, blank, contains a NUL byte, has invalid bytes, or cannot be
  # encoded as UTF-8.
  module_function def utf8_path(value)
    return nil unless value.is_a?(String) && value.valid_encoding?

    utf8 = value.encoding == ENCODING ? value : value.encode(ENCODING)
    return nil if utf8.include?("\0") || utf8.strip.empty?

    utf8
  rescue EncodingError
    nil
  end

  # Shell-escaped single-line argument, or nil if value is blank, not valid
  # UTF-8, or contains ASCII control characters (e.g. newlines or terminal
  # escapes) that would break a single-line copy-paste command or Markdown
  # code fence.
  module_function def shell_command_arg(value)
    utf8 = utf8_path(value)
    return nil unless utf8
    return nil if utf8.match?(/[\x00-\x1f\x7f]/)

    Shellwords.escape(utf8)
  end

  # Builds a copy-pasteable follow-up `agent-council` command for a
  # SINGLE-AGENT REVIEW or FULL AGENT COUNCIL REVIEW verdict, or nil when no
  # follow-up command applies (verdict is :none / nil, or prompt_path is
  # missing/unsafe). For :single, appends "$AGENT_COUNCIL_SINGLE_CONFIG";
  # for :full, appends full_config_path when given (omitting it when the
  # default config applies).
  module_function def proposed_next_command(verdict, prompt_path, full_config_path: nil)
    prompt_arg = shell_command_arg(prompt_path)
    return nil unless prompt_arg

    case verdict
    when :single
      "agent-council #{prompt_arg} \"$#{ENV_SINGLE_CONFIG_VAR}\""
    when :full
      blank_config = full_config_path.nil? ||
        (full_config_path.is_a?(String) && full_config_path.valid_encoding? &&
          full_config_path.ascii_only? && full_config_path.strip.empty?)
      if blank_config
        "agent-council #{prompt_arg}"
      else
        config_arg = shell_command_arg(full_config_path)
        return nil unless config_arg

        "agent-council #{prompt_arg} #{config_arg}"
      end
    end
  end

  # For --consolidate: returns the config path to include in a FULL AGENT
  # COUNCIL REVIEW proposed command, or nil when the default config
  # (./agent-council.yml or ~/.agent-council.yml) applies. Older runs without
  # config_source fall back to the run's own config copy.
  module_function def consolidate_full_config_path(config_path, config_source)
    default_config = resolve_config_path(nil)
    source = utf8_path(config_source)
    return nil if default_config && source == display_source_path(default_config)

    if source
      expanded =
        begin
          File.expand_path(source)
        rescue ArgumentError
          nil
        end
      return relative_path(expanded) if expanded && File.file?(expanded)
    end

    relative_path(config_path)
  end

  # Walks text line by line, tracking top-level CommonMark fenced code blocks
  # (0-3 leading spaces, three or more backticks or tildes, closed by a fence
  # of the same character at least as long; a backtick fence's info string
  # can't contain a backtick). Yields each non-fence line and its character
  # offset in text outside a code block when a block is given, and returns
  # the unclosed fence delimiter (or nil if text ends outside a code fence).
  # Fences nested in block quotes or deeply indented list items aren't tracked.
  module_function def each_unfenced_line(text)
    open_fence = nil
    offset = 0
    text.each_line do |line|
      line_start = offset
      offset += line.length
      if (match = line.match(/\A {0,3}(`{3,}|~{3,})/))
        fence = match[1]
        if open_fence.nil?
          open_fence = fence unless fence.start_with?('`') && match.post_match.include?('`')
          next if open_fence
        elsif fence[0] == open_fence[0] && fence.size >= open_fence.size && match.post_match.strip.empty?
          open_fence = nil
          next
        end
      end
      yield line, line_start if open_fence.nil? && block_given?
    end
    open_fence
  end

  # True if text ends inside a fenced code block (see each_unfenced_line).
  module_function def inside_code_fence?(text)
    !each_unfenced_line(text).nil?
  end

  # Splits the consolidated report written to filename (the meta file's
  # name: run_agent creates it exclusively, so the name stays taken from
  # then on and concurrent consolidations of the same configuration can't
  # both succeed) in run_dir into a findings file, free of front matter and
  # tables so it can be pasted into a chat as is, the meta file with the
  # rest, rewritten in place, and (when an optional === NEXT PROMPT ===
  # section is present) recommended-next-prompt.md (overwriting any earlier
  # one, unless protected_names includes that name). head: the header
  # run_agent put before the model's text, which stays in the meta file;
  # labels: the analysts' full labels, for the findings file's legend; info:
  # lines (without bullets) identifying the run, for its top (a
  # "Recommended next prompt:" line is appended automatically). When the
  # findings end with a SINGLE-AGENT REVIEW or FULL AGENT COUNCIL REVIEW
  # verdict and a prompt path is available (the extracted follow-up prompt,
  # else prompt_path), a fenced `Proposed command:` block is appended at the
  # end of the findings file. Returns [findings_name, meta_name,
  # next_prompt_name, proposed_command], or, if the report can't be split or
  # the split files can't be written, [unsplit_or_original_name, nil, nil,
  # nil], with a warning. consolidator: its config entry, which names the
  # split files.
  module_function def split_consolidated_report(run_dir, filename, file_prefix, consolidator, head, labels,
    info = [], protected_names: [], prompt_path: nil, full_config_path: nil)
    written = []
    path = File.join(run_dir, filename)
    unsplit_name = consolidated_filename(file_prefix, consolidator)
    findings_name = consolidated_filename(file_prefix, consolidator, 'findings')
    content = File.read(path, encoding: ENCODING)
    front = content[FRONT_MATTER_REGEX] || ''
    body = content.delete_prefix(front)
    # The header run_agent put before the model's text must still be there,
    # or it would end up in the findings file.
    if head && !body.start_with?("#{head}\n")
      warn "Could not split #{relative_path(path)}: its header is not what was written"
      return keep_unsplit(run_dir, filename, unsplit_name)
    end
    parts, problem = consolidated_split(head ? body.delete_prefix("#{head}\n") : body)
    unless parts
      warn "Not splitting #{relative_path(path)}: #{problem}"
      return keep_unsplit(run_dir, filename, unsplit_name)
    end

    findings, meta = parts
    next_prompt_problem = nil
    if contains_marker?(findings, CONSOLIDATED_NEXT_PROMPT_MARKER)
      next_prompt_problem = "#{CONSOLIDATED_NEXT_PROMPT_MARKER} appeared before #{CONSOLIDATED_META_MARKER}"
      next_prompt = nil
    else
      meta, next_prompt, next_prompt_problem = extract_next_prompt(meta)
    end
    if next_prompt_problem
      warn "Not extracting recommended next prompt from #{relative_path(path)}: #{next_prompt_problem}"
    end
    target_next_prompt_name = recommended_next_prompt_filename(protected_names)
    next_prompt_name = next_prompt ? target_next_prompt_name : nil
    verdict = recommended_review_verdict(findings)
    command_prompt_path =
      if next_prompt_name
        relative_path(File.join(run_dir, next_prompt_name))
      elsif (safe_prompt = utf8_path(prompt_path))
        relative_path(safe_prompt)
      end
    proposed_command = proposed_next_command(verdict, command_prompt_path,
      full_config_path: full_config_path)

    findings_info = [*info, "Recommended next prompt: #{next_prompt_name || '[none]'}"]
    about = findings_info.map { |line| "- #{line}\n" }.join
    legend = labels.map { |label| "- #{label}" }.join("\n")
    findings_body =
      if proposed_command
        "#{findings.rstrip}\n\nProposed command:\n\n```sh\n#{proposed_command}\n```\n"
      else
        findings
      end
    # Recorded once the file exists, even if writing it then fails, so
    # cleanup removes a partial file; one that was already there (the
    # exclusive create raises) is not ours to remove.
    File.open(File.join(run_dir, findings_name), 'wx') do |file|
      written << findings_name
      file.write("# Consolidated Findings\n\n#{about}\nAgents consulted (agent number, harness, " \
                 "provider, model):\n\n#{legend}\n\n#{findings_body}")
    end
    # Stage the next prompt beside its target before touching meta, so a
    # disk-full write fails cleanly without clobbering any pre-existing prompt
    # file; rename it into place only after meta succeeds.
    next_prompt_tmp = nil
    if next_prompt_name
      next_prompt_path = File.join(run_dir, next_prompt_name)
      next_prompt_tmp = "#{next_prompt_path}.#{Process.pid}.tmp"
      written << File.basename(next_prompt_tmp)
      File.write(next_prompt_tmp, next_prompt)
    end
    # Replaced atomically, so the whole report survives a failed write.
    atomic_write(path, "#{front}#{head}\n#{meta.lstrip}")
    begin
      if next_prompt_tmp
        File.rename(next_prompt_tmp, next_prompt_path)
        written.delete(File.basename(next_prompt_tmp))
      elsif next_prompt_problem.nil?
        # Remove any stale prompt file left by an earlier consolidation when a
        # clean split has no === NEXT PROMPT === marker, so the directory stays
        # consistent with "[none]" without discarding an existing prompt on a
        # malformed marker (never touches protected inputs).
        stale_path = File.join(run_dir, target_next_prompt_name)
        FileUtils.rm_f(stale_path) if File.file?(stale_path)
      end
    rescue
      atomic_write(path, content)
      raise
    end
    [findings_name, filename, next_prompt_name, proposed_command]
  rescue => e
    # A failed split must not fail the consolidation, whose model call is
    # already paid for and whose report is intact. Without an unsplit name
    # (a consolidator entry that can't name a file, which validation rules
    # out), there is nothing to fall back to, so the error is raised as is.
    raise unless unsplit_name

    warn "Could not split #{relative_path(path)}: #{e.message}"
    written.each { |name| FileUtils.rm_f(File.join(run_dir, name)) }
    keep_unsplit(run_dir, filename, unsplit_name)
  end

  # Renames the report filename to unsplit_name, unless that is taken (then
  # it stays as it is). Returns the name it ends up under and nil, nil, nil,
  # as split_consolidated_report does for an unsplit report.
  module_function def keep_unsplit(run_dir, filename, unsplit_name)
    target = File.join(run_dir, unsplit_name)
    if File.exist?(target)
      warn "#{relative_path(target)} exists; leaving the report as #{filename}"
      return [filename, nil, nil, nil]
    end

    File.rename(File.join(run_dir, filename), target)
    [unsplit_name, nil, nil, nil]
  rescue SystemCallError => e
    warn "Could not rename #{filename} to #{unsplit_name} (#{e.message}); leaving the report as #{filename}"
    [filename, nil, nil, nil]
  end

  # A valid, single-line UTF-8 project_root string, or nil when absent,
  # blank, or not a string (e.g. from a hand-edited or older report).
  module_function def normalized_project_root(value)
    return nil unless value.is_a?(String)

    line = plain_line(String.new(value, encoding: ENCODING).scrub)
    line.empty? ? nil : line
  end

  # Markdown table of the report's main front-matter fields and the agent's
  # duration and usage, leading the body (under the title, in consolidated
  # reports, followed by sources_table). agent: the agent's config entry.
  module_function def byline_table(meta, agent)
    fields = {
      'role'            => meta['role'],
      'agent'           => (meta['agent_index'] ? "##{meta['agent_index']}" : nil),
      'query'           => meta['query'],
      'project_root'    => normalized_project_root(meta['project_root']),
      'harness'         => Harnesses.name_of(agent),
      'provider'        => agent['provider'],
      'model'           => agent['model'],
      'timestamp'       => meta['timestamp'],
      'consolidated_at' => meta['consolidated_at'],
      'duration'        => meta['duration'],
      'usage'           => format_usage(meta['usage']),
      'warnings'        => (Array(meta['warnings']).join('; ') unless Array(meta['warnings']).empty?),
    }.compact
    rows = fields.map { |field, value| "| #{field} | #{table_cell(value)} |" }
    <<~TABLE
      | Field     | Value |
      | :-------- | :---------------------------- |
      #{rows.join("\n")}
    TABLE
  end

  # A value as one Markdown table cell: a plain_line, with its pipes and
  # backslashes escaped, so text such as a refused `a | b` or `grep '\|'`
  # command can't add columns or rows.
  module_function def table_cell(value)
    plain_line(value).gsub(/[\\|]/) { |char| "\\#{char}" }
  end

  # Markdown table of a consolidated report's sources, one row per label in
  # sources, with that agent's duration and usage from source_runs (label =>
  # run.json entry); - where unknown. Input counts cached input too.
  module_function def sources_table(sources, source_runs)
    rows = sources.map do |label|
      run = source_runs[label] || {}
      seconds = run['duration_seconds']
      duration = seconds.is_a?(Numeric) ? format_duration(seconds) : '-'
      "| #{[label, duration, *usage_cells(run['usage'])].join(' | ')} |"
    end
    <<~TABLE
      ### Sources

      | Source | Duration | Input | Cached | Output | Est. Cost |
      | :----- | -------: | ----: | -----: | -----: | --------: |
      #{rows.join("\n")}
    TABLE
  end

  # Runs the configured consolidator model over a run's reports and writes
  # its report into the same run dir. Returns [label, ok, detail, usage,
  # meta_name, warnings, next_prompt_name, proposed_command], as run_agent
  # does with meta_name, next_prompt_name, and proposed_command added: detail
  # is the findings file's name when the report was split (see
  # split_consolidated_report), meta_name the meta file's (nil when unsplit
  # or failed), next_prompt_name the extracted follow-up prompt file's (nil
  # when absent, unsplit, or failed), and proposed_command the copy-pasteable
  # follow-up command (nil when no follow-up review applies, unsplit, or
  # failed); never raises.
  # analyst_runs: the run's run.json analyst entries, for the sources
  # table's durations and usage. failures: as for consolidation_prompt.
  # pool: as for run_agent. on_command: as for run_agent; pre-spawn
  # failures emit a null-argv error entry so commands.json['consolidations']
  # stays aligned with run.json['consolidations'].
  module_function def run_consolidation(consolidator, original_prompt, run_dir, file_prefix,
    meta: {}, prompt_path: nil, full_config_path: nil, failures: [], analyst_runs: [], pool: nil,
    on_command: nil)
    command_reported = false
    consolidated_at = nil
    report_cmd = ->(entry) do
      command_reported = true
      on_command&.call(entry)
    end
    if (error = entry_error(consolidator))
      detail = "config entry #{error}"
      report_cmd.call(command_entry(consolidator, nil, nil, error: detail))
      return ['consolidator', false, detail, nil, nil, [], nil, nil]
    end

    reports = collect_reports(File.join(run_dir, REVIEWS_DIR_NAME))
    if reports.empty?
      detail = "no reports found in #{relative_path(File.join(run_dir, REVIEWS_DIR_NAME))}"
      report_cmd.call(command_entry(consolidator, nil, nil, error: detail))
      return [agent_descriptor(consolidator), false, detail, nil, nil, [], nil, nil]
    end

    prompt = consolidation_prompt(original_prompt, reports, failures)
    source_runs = analyst_runs.grep(Hash).to_h do |run|
      [agent_descriptor(run, run['agent_index']), run]
    end
    # timestamp is the run's start; consolidated_at is this consolidation's,
    # which is later when done by --consolidate.
    consolidated_at = iso_timestamp(Time.now)
    meta = meta.merge('role' => 'consolidator', 'consolidated_at' => consolidated_at,
      'sources' => reports.map(&:first))
    prompt_line = prompt_path ? "### Prompt: #{prompt_path}\n\n" : ''
    head = nil
    header = ->(run_fields) do
      head = "# Consolidated Report\n\n#{prompt_line}" \
        "#{byline_table(meta.merge(run_fields), consolidator)}\n" \
        "#{sources_table(meta['sources'], source_runs)}"
    end
    run_agent_opts = {
      filename: consolidated_filename(file_prefix, consolidator, 'meta'),
      header:   header,
      meta:     meta,
      pool:     pool,
    }
    run_agent_opts[:on_command] = report_cmd if on_command
    label, ok, detail, usage, warnings = run_agent(consolidator, prompt, run_dir, file_prefix,
      **run_agent_opts)
    warnings = Array(warnings)
    if ok
      labels = reports.map(&:first)
      project_root = normalized_project_root(meta['project_root'])
      info = ["Run: #{file_prefix}",
        project_root && "Project Root: #{project_root}",
        prompt_path && "Prompt: #{File.basename(prompt_path)}",
        "Consolidated by: #{agent_descriptor(consolidator)}, #{meta['consolidated_at']}",
        ("Consolidator warnings: #{plain_line(warnings.join('; '))}" unless warnings.empty?)].compact
      protected_names = [meta['prompt_file'], meta['config_file'],
        File.basename(ANALYST_FORMAT_PATH), RUN_FILENAME, COMMANDS_FILENAME].compact
      detail, meta_name, next_prompt_name, proposed_command = split_consolidated_report(run_dir, detail,
        file_prefix, consolidator, head, labels, info,
        protected_names: protected_names, prompt_path: prompt_path, full_config_path: full_config_path)
    end
    [label, ok, detail, usage, meta_name, warnings, next_prompt_name, proposed_command]
  rescue => e
    detail = failure_reason("#{e.class}: #{e.message}")
    unless command_reported
      report_cmd.call(command_entry(consolidator, nil, nil,
        consolidated_at: consolidated_at, error: detail))
    end
    [agent_descriptor(consolidator), false, detail, nil, nil, [], nil, nil]
  end

  module_function def relative_path(path)
    path = File.expand_path(path)
    cwd = File.expand_path(Dir.pwd)
    return path unless path == cwd || path.start_with?(cwd + File::SEPARATOR)

    path.delete_prefix(cwd + File::SEPARATOR)
  end

  # The front matter's timestamp format: ISO 8601 with the UTC offset.
  module_function def iso_timestamp(time)
    time.strftime('%Y-%m-%dT%H:%M:%S%:z')
  end

  # Whole seconds as HH:MM:SS (hours may exceed 99); rounds to the nearest second.
  module_function def format_duration(seconds)
    total = seconds.round
    format('%02d:%02d:%02d', total / 3600, total % 3600 / 60, total % 60)
  end

  # Token usage (see Harnesses::Harness.usage) as e.g. "1.2M in (900.0k
  # cached) / 30.5k out, $0.85", where "in" counts all input, cached or
  # not. The cost is left out when unknown. nil for nil usage.
  module_function def format_usage(usage)
    input, cached, output, cost = usage_figures(usage)
    return nil unless input

    cached_note = " (#{format_token_count(cached)} cached)" if cached.positive?
    text = "#{format_token_count(input)} in#{cached_note} / #{format_token_count(output)} out"
    cost ? "#{text}, #{format_cost(cost)}" : text
  end

  # Display cells for a usage's input (cached included), cached input,
  # output, and cost; - for each unknown one.
  module_function def usage_cells(usage)
    input, cached, output, cost = usage_figures(usage)
    counts = [input, cached, output].map { |count| count ? format_token_count(count) : '-' }
    [*counts, cost ? format_cost(cost) : '-']
  end

  # [input (cached or not), cached input, output, cost (nil when unknown)]
  # from a usage hash (see Harnesses::Harness.usage), or nil for unknown usage.
  module_function def usage_figures(usage)
    return nil unless usage.is_a?(Hash)

    cached = usage['cache_read'].to_i
    cost = usage['cost'] if usage['cost'].is_a?(Numeric) && usage['cost'].positive?
    [usage['input'].to_i + cached + usage['cache_write'].to_i, cached, usage['output'].to_i, cost]
  end

  # 950, 45.2k, 1.2M.
  module_function def format_token_count(count)
    return count.to_s if count < 1000

    count < 999_950 ? format('%.1fk', count / 1e3) : format('%.1fM', count / 1e6)
  end

  module_function def format_cost(dollars)
    dollars < 0.01 ? '<$0.01' : format('$%.2f', dollars)
  end

  # The sum of usage hashes (see Harnesses::Harness.usage), ignoring nils
  # (and anything else not a hash); nil if there are none.
  # The cost is summed only if every usage has one, so a partial total
  # isn't presented as the whole.
  module_function def sum_usage(usages)
    usages = usages.grep(Hash)
    return nil if usages.empty?

    total = %w[input output cache_read cache_write].to_h { |key| [key, usages.sum { |u| u[key].to_i }] }
    costs = usages.map { |u| u['cost'] }
    costs.all?(Numeric) ? total.merge('cost' => costs.sum.round(6)) : total
  end

  # The summed cost of the usages whose cost is known, and how many those
  # are, for when sum_usage leaves the cost out because some are unknown
  # (e.g. a Codex agent's, which Codex doesn't price). [nil, 0] if none is.
  module_function def known_cost(usages)
    costs = usages.grep(Hash).map { |u| u['cost'] }.grep(Numeric)
    [costs.empty? ? nil : costs.sum.round(6), costs.size]
  end

  # The run dir's machine-readable record of its analysts and consolidations.
  RUN_FILENAME = 'run.json'

  # The run dir's machine-readable record of the constructed argv and
  # harness-specific env overrides used to launch each analyst and
  # consolidation.
  COMMANDS_FILENAME = 'commands.json'

  # Fixed names reserved inside a run dir (matched case-insensitively
  # against copied prompt/config names so inputs never collide with
  # agent-council's own outputs).
  RESERVED_RUN_NAMES = {
    REVIEWS_DIR_NAME  => "the run dir's subdirectory for analyst reports",
    RUN_FILENAME      => "the run dir's machine-readable run record",
    COMMANDS_FILENAME => "the run dir's harness command record",
  }.freeze

  # A run.json entry for an agent's run_agent result and its elapsed
  # seconds: its report's path under dir (the run dir's reviews_dir for
  # analysts) on success, its error on failure. The harness is per entry,
  # so a run can mix harnesses. meta_report: for a consolidation whose
  # report was split (its detail is the findings file's name), the other
  # file, which carries the front matter. recommended_next_prompt: the
  # extracted follow-up review prompt file's name, recorded only if written.
  # warnings: the agent's warnings (see run_agent), recorded only if there
  # are any.
  module_function def run_entry(agent, ok, detail, elapsed, usage, index: nil, dir: nil, meta_report: nil,
    recommended_next_prompt: nil, warnings: nil)
    entry = { 'agent_index' => index, 'harness' => Harnesses.name_of(agent), 'provider' => agent['provider'],
      'model' => agent['model'], 'ok' => ok }.compact
    entry[ok ? 'report' : 'error'] = ok && dir ? File.join(dir, detail) : detail
    entry['meta_report'] = (dir ? File.join(dir, meta_report) : meta_report) if ok && meta_report
    if ok && recommended_next_prompt
      entry['recommended_next_prompt'] =
        dir ? File.join(dir, recommended_next_prompt) : recommended_next_prompt
    end
    entry['warnings'] = warnings if warnings.is_a?(Array) && !warnings.empty?
    entry.merge('duration_seconds' => elapsed.round(1), 'usage' => usage)
  end

  # Writes the run dir's run.json: every analyst's and consolidation's
  # entry (see run_entry), their total usage, how many entries it covers
  # (those that reported usage), and the summed cost of the entries whose
  # cost is known, with how many they are (see known_cost). Replaced
  # atomically (see atomic_write). A failure to write it is only warned
  # about: the reports are what matter.
  module_function def write_run_file(run_dir, analysts, consolidations)
    usages = (analysts + consolidations).map { |entry| entry['usage'] }
    cost, cost_runs = known_cost(usages)
    data = { 'analysts' => analysts, 'consolidations' => consolidations,
      'total_usage' => sum_usage(usages), 'total_usage_runs' => usages.grep(Hash).size,
      'known_cost' => cost, 'known_cost_runs' => cost_runs }
    path = File.join(run_dir, RUN_FILENAME)
    atomic_write(path, "#{JSON.pretty_generate(data)}\n")
  rescue SystemCallError => e
    warn "Could not write #{relative_path(path)}: #{e.message}"
  end

  # Writes content to path by way of a temporary file beside it, renamed
  # into place, so a reader or a Ctrl-C never sees it half written and a
  # failed write leaves what was there before. The temporary file is
  # removed in ensure (including on Interrupt) unless the rename succeeded.
  module_function def atomic_write(path, content)
    temp = "#{path}.#{Process.pid}.tmp"
    renamed = false
    File.write(temp, content)
    File.rename(temp, path)
    renamed = true
  ensure
    FileUtils.rm_f(temp) unless renamed
  end

  # [analysts, consolidations] from a run dir's run.json, or nil if it is
  # missing or malformed.
  module_function def read_run_file(run_dir)
    data = JSON.parse(File.read(File.join(run_dir, RUN_FILENAME), encoding: ENCODING))
    lists = data.values_at('analysts', 'consolidations') if data.is_a?(Hash)
    lists if lists&.all?(Array)
  rescue SystemCallError, JSON::ParserError
    nil
  end

  # A commands.json entry for one analyst or consolidation launch. For a
  # pre-spawn consolidation failure (where no harness process was started),
  # argv and env are nil and error explains why, keeping
  # commands.json['consolidations'] aligned with run.json['consolidations'].
  module_function def command_entry(agent, argv, env, index: nil, consolidated_at: nil, error: nil)
    entry = {
      'agent_index'     => index,
      'consolidated_at' => consolidated_at,
      'harness'         => (Harnesses.name_of(agent) if agent.is_a?(Hash)),
      'provider'        => (agent['provider'] if agent.is_a?(Hash)),
      'model'           => (agent['model'] if agent.is_a?(Hash)),
    }.compact
    entry['argv'] = argv
    entry['env'] = env
    entry['error'] = error if error
    entry
  end

  # Recursively coerces Strings to valid UTF-8 so JSON.pretty_generate
  # cannot raise on invalid bytes in config values or paths.
  module_function def scrub_json_value(value)
    case value
    when String
      String.new(value, encoding: ENCODING).scrub
    when Array
      value.map { |item| scrub_json_value(item) }
    when Hash
      value.each_with_object({}) { |(k, v), out| out[scrub_json_value(k.to_s)] = scrub_json_value(v) }
    else
      value
    end
  end

  # Writes the run dir's commands.json atomically. Analysts are ordered by
  # agent_index; extra preserves any unknown top-level keys from an
  # existing file (on --consolidate). Write failures are non-fatal and
  # deduplicated per distinct warning message when warned is provided.
  module_function def write_commands_file(run_dir, analysts, consolidations, extra: {}, warned: nil)
    path = File.join(run_dir, COMMANDS_FILENAME)
    ordered = analysts.sort_by.with_index do |entry, i|
      idx = entry['agent_index'] if entry.is_a?(Hash)
      sort_idx = idx.is_a?(Numeric) && !(idx.is_a?(Float) && idx.nan?) ? idx : Float::INFINITY
      [sort_idx, i]
    end
    data = extra.merge('analysts' => ordered, 'consolidations' => consolidations)
    atomic_write(path, "#{JSON.pretty_generate(scrub_json_value(data))}\n")
  rescue SystemCallError, JSON::GeneratorError, EncodingError => e
    message = "Could not write #{relative_path(path)}: #{e.message}"
    return if warned&.include?(message)

    warned << message if warned
    warn message
  end

  # Reads a run dir's commands.json, returning a tagged status so
  # --consolidate never overwrites a malformed, wrong-shape, or unreadable
  # file and can warn accurately:
  # - [:ok, data]        valid JSON object with Hash entries in 'analysts'
  #                      (numeric or omitted 'agent_index') and 'consolidations'
  # - [:missing]         commands.json does not exist
  # - [:unreadable, msg] OS error reading the file (e.g. permissions)
  # - [:invalid, reason] malformed JSON or unexpected top-level/entry shape
  module_function def read_commands_file(run_dir)
    path = File.join(run_dir, COMMANDS_FILENAME)
    return [:missing] unless File.exist?(path)

    data = JSON.parse(File.read(path, encoding: ENCODING))
    unless data.is_a?(Hash) && data['analysts'].is_a?(Array) && data['consolidations'].is_a?(Array)
      return [:invalid, 'expected a JSON object with analysts and consolidations arrays']
    end

    valid_analyst = ->(e) { e.is_a?(Hash) && (e['agent_index'].nil? || e['agent_index'].is_a?(Numeric)) }
    unless data['analysts'].all?(&valid_analyst) && data['consolidations'].all?(Hash)
      return [:invalid, 'expected hash entries with numeric or omitted agent_index']
    end

    [:ok, data]
  rescue Errno::ENOENT
    [:missing]
  rescue SystemCallError => e
    [:unreadable, e.message]
  rescue JSON::ParserError, EncodingError => e
    [:invalid, e.message]
  end

  # Runs the block; returns [block_result, elapsed_seconds] (monotonic clock).
  module_function def timed
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = yield
    [result, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
  end

  RESULT_HEADINGS = ['Ok', 'Duration', 'Agent', 'In', 'Cached', 'Out', 'Est. Cost'].freeze
  # The usage columns, right-aligned so their figures line up.
  RIGHT_ALIGNED_COLUMNS = (3..6)

  # Indented result table lines for [label, ok, detail, elapsed, usage]
  # results (any further elements, such as warnings, are ignored): a
  # heading row, then one row per result, with ✓ or ✗ and its usage (as
  # for usage_cells), then the failures' errors, if any, listed below the
  # table so long messages don't widen it. Report filenames
  # aren't shown: an analyst's is found by its agent number, and the
  # consolidated report is at the run dir's top level. display: labels to
  # show in the Agent column in place of the results' (see aligned_labels).
  module_function def format_result_table(results, display: {})
    rows = results.map do |label, ok, _detail, elapsed, usage|
      [ok ? '✓' : '✗', format_duration(elapsed), display.fetch(label, label), *usage_cells(usage)]
    end
    table = [RESULT_HEADINGS, *rows]
    widths = table.transpose.map { |column| column.map { |cell| display_width(cell) }.max }
    lines = table.map do |row|
      cells = row.each_with_index.map do |cell, i|
        padding = ' ' * (widths[i] - display_width(cell))
        RIGHT_ALIGNED_COLUMNS.cover?(i) ? padding + cell : cell + padding
      end
      "  #{cells.join('  ')}".rstrip
    end
    errors = results.reject { |_, ok| ok }.map { |label, _, detail| "    #{label}: #{detail}" }
    errors.empty? ? lines : [*lines, '', '  Errors:', *errors]
  end

  # "; <total usage>" for a summary line, noting how many of the agents it
  # covers when some reported no usage; "" when none reported any. When
  # only some agents' cost is known, the total leaves the cost out, so the
  # known agents' cost follows, with how many they are.
  module_function def usage_summary(usages)
    sum = sum_usage(usages)
    total = format_usage(sum)
    return '' unless total

    reported = usages.grep(Hash).size
    text = "; #{total}#{" (from #{reported} of #{usages.size} agents)" if reported < usages.size}"
    cost, cost_runs = known_cost(usages)
    return text if sum.key?('cost') || cost.nil? || !cost.positive?

    "#{text}; #{format_cost(cost)} for the #{cost_runs} of #{usages.size} agents having an estimated cost"
  end

  # East Asian wide and fullwidth characters (CJK, Hangul, fullwidth forms,
  # most emoji), which terminals show two columns wide.
  WIDE_CHAR = Regexp.new(
    '[\u1100-\u115F\u2E80-\u303E\u3041-\u33FF\u3400-\u4DBF\u4E00-\u9FFF' \
    '\uA000-\uA4CF\uAC00-\uD7A3\uF900-\uFAFF\uFE30-\uFE4F\uFF00-\uFF60' \
    '\uFFE0-\uFFE6\u{1F300}-\u{1F64F}\u{1F900}-\u{1F9FF}\u{20000}-\u{3FFFD}]'
  )
  # Combining marks and zero-width characters, which take no column.
  ZERO_WIDTH_CHAR = /[\p{Mn}\p{Me}\u200B-\u200F\uFEFF]/

  # The number of terminal columns text takes: as String#length, but
  # counting wide characters as two and zero-width ones as none.
  # Approximate (e.g. ambiguous-width characters count as one), but enough
  # to keep result tables aligned.
  module_function def display_width(text)
    text.length + text.scan(WIDE_CHAR).size - text.scan(ZERO_WIDTH_CHAR).size
  end

  # How an agent's process ended, for a failure's reason: "exited N", or
  # "was stopped by SIGNAME" for one a signal stopped (e.g. the user's
  # kill -TERM -PID), which has no exit status.
  module_function def exit_description(status)
    return "exited #{status.exitstatus}" unless status.signaled?

    name =
      begin
        Signal.signame(status.termsig)
      rescue ArgumentError # JRuby, for a signal with no name; MRI returns nil
        nil
      end
    "was stopped by #{name ? "SIG#{name}" : "signal #{status.termsig}"}"
  end

  # Prints how to see what the agents are doing while they run.
  module_function def puts_ps_hint
    puts "\nRun this in another terminal to see (sub)process statuses:\nagent-council-ps #{Process.pid}"
  end

  # Prints the consolidator's pid line as it starts (see ProgressPrinter).
  module_function def puts_spawned(label, pid)
    ProgressPrinter.puts_live([ProgressPrinter.spawned_line(label, pid)])
  end

  # Prints the "--- Consolidation complete ---" (or error) marker.
  module_function def puts_consolidation_status(ok)
    puts "\n--- Consolidation #{ok ? 'complete' : 'error'} ---"
  end

  # The keys every config entry (agent or consolidator) must give, each a
  # nonblank string. None has a default: a default harness or provider
  # would go stale as harnesses change, so a config says what it runs.
  ENTRY_KEYS = %w[harness provider model].freeze

  # What kind of YAML value a value is, for error messages.
  module_function def yaml_kind(value)
    case value
    when Hash then 'a mapping'
    when Array then 'a list'
    when String then 'a string'
    when nil then 'null'
    when true, false then 'a boolean'
    when Numeric then 'a number'
    else "a #{value.class.name.downcase}" # unreachable from safe_load, which rejects dates
    end
  end

  # 'a', 'a' and 'b', 'a', 'b', and 'c': names quoted and joined.
  module_function def quoted_list(names)
    quoted = names.map { |name| "'#{name}'" }
    quoted.size < 3 ? quoted.join(' and ') : "#{quoted[0..-2].join(', ')}, and #{quoted.last}"
  end

  # Why a config entry can't be run, as a phrase following the entry's
  # name, or nil if it can: it must be a mapping giving each of ENTRY_KEYS
  # as a nonblank string, and its harness must be a known one. Every
  # problem is named, so one edit can fix them all.
  module_function def entry_error(entry)
    known = Harnesses::BY_NAME.keys
    return "must be a mapping giving #{entry_needs}, but is #{yaml_kind(entry)}" unless entry.is_a?(Hash)

    missing = ENTRY_KEYS.select { |key| entry[key].nil? }
    blank = ENTRY_KEYS.select { |key| entry[key].is_a?(String) && blank_value?(entry[key]) }
    non_strings = ENTRY_KEYS.reject { |key| entry[key].nil? || entry[key].is_a?(String) }
    problems = []
    problems << "is missing #{quoted_list(missing)}" unless missing.empty?
    unless blank.empty?
      problems << "gives #{blank.size == 1 ? 'a blank' : 'blank values for'} #{quoted_list(blank)}"
    end
    non_strings.each do |key|
      value = entry[key]
      # Quoting fixes a scalar YAML read as a number, date, or boolean, but
      # no quoted value but a known name makes a harness valid.
      fix =
        if key == 'harness' then " (known: #{known.join(', ')})"
        elsif !value.is_a?(Hash) && !value.is_a?(Array) then ' (quote it)'
        end
      problems << "gives '#{key}' as #{yaml_kind(value)}, #{value.inspect}, not a string#{fix}"
    end
    harness = entry['harness']
    if harness.is_a?(String) && !blank_value?(harness) && !known.include?(harness)
      problems << "names an unknown harness, #{harness.inspect} (known: #{known.join(', ')})"
    end
    return if problems.empty?

    problems.join('; ')
  end

  # The keys every entry gives, with the known harnesses.
  module_function def entry_needs
    "#{quoted_list(ENTRY_KEYS)} (harness: #{Harnesses::BY_NAME.keys.join(', ')})"
  end

  # True if a config value counts as missing: absent, null, or blank.
  module_function def blank_value?(value)
    value.nil? || (value.is_a?(String) && value.strip.empty?)
  end

  # Added after the errors when an entry gives no harness, which may be
  # one from a 0.1.0 config, when every entry ran under pi.
  MISSING_HARNESS_HINT =
    "If this is a 0.1.0 config, it ran every entry under pi: add 'harness: pi' to each entry."

  # Aborts, if any of entries (a Hash of name, e.g. "'agents' entry #2", to
  # config entry) has an error, with one line per bad entry, naming the
  # config file, so one edit can fix them all. When a bad entry is a
  # mapping without a harness, a line saying what every entry needs
  # follows, and then hint, if no entry gives a harness (as in a 0.1.0
  # config; a config that names some may have a typo instead).
  module_function def abort_on_entry_errors(entries, config_path, hint: MISSING_HARNESS_HINT)
    bad = entries.filter_map { |name, entry| (error = entry_error(entry)) && [name, entry, error] }
    return if bad.empty?

    lines = bad.map { |name, _entry, error| "#{name} in #{config_path} #{error}" }
    harnessless = ->(entry) { entry.is_a?(Hash) && blank_value?(entry['harness']) }
    if bad.any? { |_name, entry, _error| harnessless.(entry) }
      lines << "Every entry needs #{entry_needs}."
      lines << hint if entries.values.all?(&harnessless)
    end
    abort lines.join("\n")
  end

  # True if `name` (a bare command name) is an executable file in a PATH
  # directory. Checked up front so a missing harness fails before any run
  # dir is created, rather than as an Errno::ENOENT from every agent. An
  # empty PATH entry means the current directory, as it does for execvp (-1
  # keeps a trailing empty entry).
  module_function def executable_on_path?(name)
    ENV.fetch('PATH', '').split(File::PATH_SEPARATOR, -1).map { |dir| dir.empty? ? '.' : dir }.any? do |dir|
      path = File.join(dir, name)
      File.executable?(path) && !File.directory?(path)
    end
  end

  # "<harness> / <provider> / <model>" (or "#<index> <harness> / <provider> /
  # <model>" when indexed) for a config entry, report front matter, or
  # run.json entry.
  module_function def agent_descriptor(entry, index = nil)
    agent_label(Harnesses.name_of(entry), entry['provider'], entry['model'], index)
  end

  # AGENT_COUNCIL_OPTS as UTF-8, or nil when unset. Retagged because ENV
  # values carry the locale's encoding (binary under LANG=C), which would let
  # invalid bytes through unchecked.
  module_function def env_options_value(env = ENV)
    env[ENV_OPTS_VAR]&.dup&.force_encoding(Encoding::UTF_8)
  end

  # Shell-split tokens from AGENT_COUNCIL_OPTS, or [] when unset.
  module_function def env_options(env = ENV)
    raw = env_options_value(env)
    return [] if raw.nil? || raw.strip.empty?

    Shellwords.shellsplit(raw)
  rescue ArgumentError, EncodingError => e # e.g. an unclosed quote, invalid UTF-8
    raise ArgumentError, "Invalid #{ENV_OPTS_VAR} value: #{e.message}"
  end

  # The line above and below the help text's header.
  HELP_RULE = ('=' * 79).freeze

  # Shown above the header by help_with_logo. Indented two
  # columns, it is 77 wide, about centered within HELP_RULE.
  LOGO = <<~'TEXT'.gsub(/^/, '  ').freeze
       _   ___ ___ _  _ _____                  [o_o]---.
      /_\ / __| __| \| |_   _|                 [o_o]---|
     / _ \ (_ | _|| .` | | |                   [o_o]---|                     O
    /_/ \_\___|___|_|\_| |_|                   [o_o]---+------>[o_o]------> /|\
      ___ ___  _   _ _  _  ___ ___ _           [o_o]---|                    / \
     / __/ _ \| | | | \| |/ __|_ _| |          [o_o]---|
    | (_| (_) | |_| | .` | (__ | || |__        [o_o]---'
     \___\___/ \___/|_|\_|\___|___|____|       analysts     consolidator    you
  TEXT

  # options: receives the parsed option values (:consolidate, :output_dir).
  # env: where -h finds the current AGENT_COUNCIL_OPTS value.
  module_function def option_parser(options = {}, env = ENV)
    OptionParser.new do |opts|
      opts.banner = <<~BANNER
        #{HELP_RULE}
        Usage:                 agent-council [options] PROMPT_FILE [CONFIG_FILE]
                               agent-council --consolidate RUN_DIR
        Repository:            #{PROJECT_URL}
        Documentation (Local): #{File.join(PROJECT_ROOT, 'README.md')}
        Cautions (Local):      #{File.join(PROJECT_ROOT, 'CAUTIONS.md')}
        Examples (Local):      #{EXAMPLES_DIR}
        Version:               #{VERSION}
        #{HELP_RULE}

        Arguments:
          PROMPT_FILE   Path to the prompt file to send to every configured model (required)
          CONFIG_FILE   Path to a YAML agent config (default: ./#{CWD_CONFIG_NAME}, else ~/#{HOME_CONFIG_NAME}; required if neither exists)
          RUN_DIR       With --consolidate, a finished run's directory (no PROMPT_FILE or CONFIG_FILE)

        Agents analyze the current directory: run from the project to be analyzed.
        agent-council does not sandbox agents; they get shell access and send what
        they read to providers. Costs are rough estimates. Read CAUTIONS.md first.

        Options:
      BANNER

      opts.on('--consolidate RUN_DIR',
        'Consolidate an existing run\'s reports, in place; runs no analysts') do |dir|
        options[:consolidate] = dir
      end

      opts.on('-o', '--output-dir DIR',
        'Base directory for run dirs, as DIR/<date>/<time>',
        "(default: ./#{DEFAULT_REPORTS_DIR_NAME})",
        'Not allowed with --consolidate') do |dir|
        options[:output_dir] = dir
      end

      opts.on('-h', '--help', 'Show this help and exit') do
        puts help_with_logo(opts)
        exit 0
      end

      opts.on('-v', '--version', 'Show the version and exit') do
        puts "agent-council #{VERSION}"
        exit 0
      end

      opts.on('--gem-dir', 'Show the root directory of the agent-council application and exit') do
        puts PROJECT_ROOT
        exit 0
      end

      opts.on('--project-url', "Show the project's GitHub URL and exit") do
        puts PROJECT_URL
        exit 0
      end

      opts.separator ''
      opts.separator 'Environment:'
      opts.separator "  #{ENV_OPTS_VAR} holds arguments inserted before the command-line ones,"
      opts.separator '  so an option given on the command line overrides the same option there.'
      opts.separator "  Example: export #{ENV_OPTS_VAR}=\"--output-dir tmp/council\""
      # Inspected, so newlines can't break -h. (A value with invalid bytes
      # never gets here: env_options rejects it first.)
      env_value = env_options_value(env).to_s
      opts.separator "  Currently set to: #{env_value.inspect}" unless env_value.strip.empty?
      opts.separator ''
      opts.separator "  #{ENV_SINGLE_CONFIG_VAR} is referenced in proposed SINGLE-AGENT REVIEW"
      opts.separator '  follow-up commands; point it at your single-agent config file.'
      opts.separator "  Example: export #{ENV_SINGLE_CONFIG_VAR}=\"$HOME/.agent-council-single.yml\""
      single_val = String.new(env[ENV_SINGLE_CONFIG_VAR].to_s, encoding: ENCODING).scrub
      opts.separator "  Currently set to: #{single_val.inspect}" unless single_val.strip.empty?
      opts.separator ''
      opts.separator 'Examples:'
      opts.separator '  agent-council my-analysis-prompt.md'
      opts.separator '  agent-council my-analysis-prompt.md other-config.yml'
      opts.separator '  agent-council -o tmp/council my-analysis-prompt.md'
      opts.separator "  agent-council --consolidate #{DEFAULT_REPORTS_DIR_NAME}/2026-09-03/09-14-02"
    end
  end

  # The help text with the logo, for --help and for a command line with no
  # prompt file. Other usage errors print the help text without it, to keep
  # the options close to the error. The logo goes inside the header's top
  # rule, with a lighter one between the two.
  module_function def help_with_logo(parser)
    parser.to_s.sub(HELP_RULE) { "#{HELP_RULE}\n#{LOGO}#{'-' * HELP_RULE.size}" }
  end

  module_function def main(argv)
    $stdout = SafeStdout.new($stdout) unless $stdout.is_a?(SafeStdout)
    abort_if_native_windows
    options = {}
    parser = option_parser(options)
    begin
      argv = parser.parse(env_options + argv)
    rescue ArgumentError => e # a malformed AGENT_COUNCIL_OPTS
      abort e.message
    rescue OptionParser::ParseError => e
      warn e.message
      warn parser
      exit 1
    end

    if options[:consolidate]
      unless argv.empty?
        warn parser
        exit 1
      end
      # The consolidation report goes into RUN_DIR itself.
      if options.key?(:output_dir)
        abort "--output-dir (given directly or in #{ENV_OPTS_VAR}) cannot be used with --consolidate, " \
          'which writes into RUN_DIR'
      end
      consolidate_run(options[:consolidate])
    end

    # Checked up front, so a bad value fails before any work, with a message
    # rather than a backtrace. A blank value (e.g. -o "$UNSET_VAR") would
    # otherwise resolve to the cwd and scatter day dirs over the project.
    if options[:output_dir]&.strip&.empty?
      abort '--output-dir needs a directory; got an empty value'
    end
    reports_root =
      begin
        reports_dir(options[:output_dir])
      rescue ArgumentError => e # e.g. ~nosuchuser/x
        abort "Invalid --output-dir #{options[:output_dir]}: #{e.message}"
      end
    # mkdir_p would fail on a file anywhere along the path, so check the
    # nearest part that exists, which is the dir itself if it exists.
    existing = reports_root
    existing = File.dirname(existing) until File.exist?(existing)
    unless File.directory?(existing)
      abort "Output dir #{relative_path(reports_root)} can't be created: " \
        "#{relative_path(existing)} is not a directory"
    end

    prompt_path = argv[0]

    if prompt_path.nil?
      warn help_with_logo(parser)
      exit 1
    end
    if argv.length > 2
      warn parser
      exit 1
    end
    abort "Prompt file not found: #{prompt_path}" unless File.file?(prompt_path)

    if argv[1] && argv[1].valid_encoding? && argv[1].ascii_only? && argv[1].strip.empty?
      abort 'Config file argument is empty ' \
        "(if you used \"$#{ENV_SINGLE_CONFIG_VAR}\", export it to your single-agent config path)"
    end
    config_path = resolve_config_path(argv[1])
    unless config_path
      abort <<~MESSAGE
        No config file given, and neither ./#{CWD_CONFIG_NAME} nor ~/#{HOME_CONFIG_NAME} exists.
        Pass a config path: agent-council PROMPT_FILE CONFIG_FILE
        Minimal config: agents: [{harness: pi, provider: ..., model: ...}]
        Sample configs: #{File.join(EXAMPLES_DIR, 'configs')}
      MESSAGE
    end
    abort "Config file not found: #{config_path}" unless File.file?(config_path)

    # Read once. Analysts receive the user's prompt followed by the
    # report-format addendum (see compose_analyst_prompt); the consolidator
    # cites the prompt alone.
    # The prompt and analyst_format.md are copied into the run dir, so the
    # exact bytes sent to each analyst are recoverable.
    prompt = File.read(prompt_path, encoding: ENCODING)
    abort "Prompt file is empty: #{prompt_path}" if prompt.empty?
    abort "Analyst format addendum missing: #{ANALYST_FORMAT_PATH}" unless File.file?(ANALYST_FORMAT_PATH)
    abort "Agent scaffold missing: #{Harnesses::SCAFFOLD_PATH}" unless File.file?(Harnesses::SCAFFOLD_PATH)
    # All three are copied into the run dir under their own names, so a
    # shared name would leave one copy in place of another.
    copied_paths = { 'prompt' => prompt_path, 'config' => config_path, 'addendum' => ANALYST_FORMAT_PATH }
    copied_names = copied_paths.transform_values { |path| File.basename(path) }
    unless copied_names.values.uniq.size == copied_names.size
      abort "The prompt, config, and #{File.basename(ANALYST_FORMAT_PATH)} need different file names, " \
        'since all three are copied into the run dir: ' \
        "#{copied_names.map { |role, name| "#{role} #{name}" }.join(', ')}"
    end
    copied_names.each do |role, name|
      reserved, description = RESERVED_RUN_NAMES.find { |key, _| key.casecmp?(name) }
      next unless reserved

      abort "The #{role} can't be named #{name}, #{description}"
    end
    analyst_prompt = compose_analyst_prompt(prompt, File.read(ANALYST_FORMAT_PATH, encoding: ENCODING))

    config = load_config(config_path)
    abort "Config file must be a YAML mapping: #{config_path}" unless config.is_a?(Hash)

    agents = config['agents']
    abort "No 'agents' list in #{config_path}" if agents.nil?
    unless agents.is_a?(Array)
      abort "'agents' in #{config_path} must be a list of entries, but is #{yaml_kind(agents)}"
    end
    abort "'agents' in #{config_path} is an empty list; it needs at least one entry" if agents.empty?
    consolidator = config['consolidator']
    entries = agents.each_with_index.to_h { |agent, i| ["'agents' entry ##{i + 1}", agent] }
    entries["'consolidator'"] = consolidator if consolidator
    abort_on_entry_errors(entries, config_path)
    if consolidator && !File.file?(CONSOLIDATE_PROMPT_PATH)
      abort "Consolidator configured but template missing: #{CONSOLIDATE_PROMPT_PATH}"
    end

    # A consolidator of false, like nil, means none, as in the check above.
    abort_unless_harnesses_installed(consolidator ? [*agents, consolidator] : agents)

    # One run dir per invocation, day-bucketed so the reports dir stays
    # navigable at volume: <reports dir>/<yyyy-mm-dd>/<hh-mm-ss>/. The dir name is pure time
    # (plus a collision suffix, see claim_run_dir); full timestamp and query
    # slug go into the report filenames (file_prefix).
    now = Time.now
    day = now.strftime('%Y-%m-%d')
    day_dir = File.join(reports_root, day)
    run_name =
      begin
        claim_run_dir(day_dir, now.strftime('%H-%M-%S'))
      rescue SystemCallError => e # e.g. no write permission
        abort "Cannot create a run dir under #{relative_path(reports_root)}: #{e.message}"
      end
    run_stamp = "#{day}-#{run_name}"
    iso_stamp = iso_timestamp(now)
    slug = query_slug(prompt_path)
    file_prefix = "#{run_stamp}_#{slug}"
    # prompt_file and config_file name the input copies in the run dir, and
    # run_stamp gives the report filenames' prefix, so --consolidate needn't
    # rely on the run dir's path.
    report_meta = { 'role' => 'analyst', 'timestamp' => iso_stamp, 'query' => slug,
      'project_root' => display_source_path(Dir.pwd),
      'prompt_file' => File.basename(prompt_path), 'config_file' => File.basename(config_path),
      'config_source' => display_source_path(config_path), 'run_stamp' => run_stamp }
    run_dir = File.join(day_dir, run_name)
    reviews_dir = File.join(run_dir, REVIEWS_DIR_NAME)
    FileUtils.mkdir_p(reviews_dir)

    # Keep the run's inputs recoverable: copy the prompt, format
    # addendum, and config. (The orchestrator is not copied: it is
    # versioned in git.)
    FileUtils.cp(prompt_path, run_dir)
    FileUtils.cp(ANALYST_FORMAT_PATH, run_dir)
    FileUtils.cp(config_path, run_dir)

    analyst_commands = []
    consolidation_commands = []
    command_warnings = []
    record_analyst_command = ->(entry) do
      analyst_commands << entry if entry
      write_commands_file(run_dir, analyst_commands, consolidation_commands, warned: command_warnings)
    end
    record_consolidation_command = ->(entry) do
      consolidation_commands << entry if entry
      write_commands_file(run_dir, analyst_commands, consolidation_commands, warned: command_warnings)
    end
    current_command_recorder = record_analyst_command
    write_commands_file(run_dir, analyst_commands, consolidation_commands, warned: command_warnings)

    # A default config's path is absolute (resolve_config_path makes it
    # so), to show which of the defaults was picked up.
    puts
    puts_paths(argv[1] ? relative_path(config_path) : "[default] #{config_path}", prompt_path, run_dir)
    display = aligned_labels(agents)
    puts "\nConfigured Review Agents (#{agents.size}):"
    display.each_value { |shown| puts "  #{shown}" }
    puts "\nConfigured Consolidator Agent:\n  #{agent_descriptor(consolidator)}" if consolidator
    puts_ps_hint
    puts "\nStarted Agents:"
    pool = WorkerPool.new(grace: INTERRUPT_GRACE_SECONDS)
    pool.trap_signals
    agents.each_with_index do |agent, i|
      index = i + 1
      pool.start do
        meta = report_meta.merge('agent_index' => index)
        (label, ok, detail, usage, warnings), elapsed = timed do
          run_agent(agent, analyst_prompt, reviews_dir, file_prefix,
            index:      index,
            meta:       meta,
            header:     ->(run_fields) { byline_table(meta.merge(run_fields), agent) },
            pool:       pool,
            on_command: pool.method(:report_command))
        end
        [label, ok, detail, elapsed, usage, warnings]
      end
    end
    # Printed here, in the main thread, as everything is (see WorkerPool).
    progress = ProgressPrinter.new(agents.size, display: display)
    results =
      begin
        pool.collect(on_spawn: progress.method(:started),
          on_command: record_analyst_command) do |label, ok, detail, elapsed, _usage, warnings|
          duration = format_duration(elapsed)
          shown = display.fetch(label, label)
          line = ok ? "  ✓ #{duration}  #{shown}" : "  ✗ #{duration}  #{shown}\n      #{detail}"
          progress.finished(label, [line, *warning_lines(warnings)])
        end
      rescue
        progress.flush_held # a worker raised; not after Ctrl-C, which prints nothing more
        raise
      end

    failed = results.count { |_, ok, _| !ok }
    puts "\nReviews (in #{relative_path(reviews_dir)}):"
    puts format_result_table(results, display: display)
    puts "\n--- Reviews complete (#{results.size - failed}/#{results.size} succeeded" \
      "#{usage_summary(results.map { |_, _, _, _, usage| usage })}) ---"
    # Written now, so it's there even if the consolidation is interrupted.
    analyst_runs = agents.zip(results).each_with_index.map do |(agent, result), i|
      _, ok, detail, elapsed, usage, warnings = result
      run_entry(agent, ok, detail, elapsed, usage, index: i + 1, dir: REVIEWS_DIR_NAME, warnings: warnings)
    end
    write_run_file(run_dir, analyst_runs, [])

    if consolidator
      puts "\nConsolidation Report (in #{relative_path(run_dir)}):"
      failures = results.reject { |_, ok| ok }.map do |label, _, detail, _, _, warnings|
        [label, failure_with_warnings(detail, warnings)]
      end
      current_command_recorder = record_consolidation_command
      full_config_path = argv[1] ? relative_path(config_path) : nil
      entry = run_and_show_consolidation(pool, consolidator, prompt, run_dir, file_prefix,
        meta: report_meta, prompt_path: prompt_path, full_config_path: full_config_path,
        failures: failures, analyst_runs: analyst_runs, on_command: record_consolidation_command)
      write_run_file(run_dir, analyst_runs, [entry])
      puts_consolidation_status(entry['ok'])
    end

    exit(failed.zero? ? 0 : 1)
  rescue Interrupt
    exit_interrupted(pool, on_command: current_command_recorder)
  end

  # --consolidate RUN_DIR: runs the consolidator over an existing
  # run's reports, writing its report into that run dir. The prompt,
  # config, and run's identity (timestamp, query, run_stamp) all come from
  # the run itself: its analysts' front matter names the prompt and config
  # copies.
  # The consolidator is the config copy's; edit that copy to try another.
  # Exits 0 only if the consolidation succeeded.
  module_function def consolidate_run(run_dir)
    abort "Run dir not found: #{run_dir}" unless File.directory?(run_dir)
    reviews_dir = File.join(run_dir, REVIEWS_DIR_NAME)
    reports = File.directory?(reviews_dir) ? collect_reports(reviews_dir) : []
    abort "No analyst reports found in #{reviews_dir}" if reports.empty?

    # From the first report that has them, so one stray or older report in
    # reviews/ doesn't block the run.
    fields = reports.map { |report| report[2] }
      .find { |f| f.values_at('prompt_file', 'config_file', 'run_stamp', 'query').all? }
    unless fields
      abort "Reports in #{reviews_dir} lack prompt_file, config_file, run_stamp, or query; " \
        'runs made before --consolidate existed cannot be consolidated'
    end
    %w[prompt_file config_file].each do |key|
      abort "Invalid #{key} in #{reviews_dir}: #{fields[key].inspect}" unless bare_name?(fields[key])
    end
    prompt_path = File.join(run_dir, fields['prompt_file'])
    config_path = File.join(run_dir, fields['config_file'])
    abort "Prompt copy not found: #{prompt_path}" unless File.file?(prompt_path)
    abort "Config copy not found: #{config_path}" unless File.file?(config_path)

    config = load_config(config_path)
    consolidator = config['consolidator'] if config.is_a?(Hash)
    abort "No consolidator in #{config_path}; add one to consolidate" unless consolidator
    abort_on_entry_errors({ "'consolidator'" => consolidator }, config_path,
      hint: "If this run predates the 'harness' key, its consolidator ran under pi: " \
        "add 'harness: pi' to the copy.")
    unless File.file?(CONSOLIDATE_PROMPT_PATH)
      abort "Consolidation template missing: #{CONSOLIDATE_PROMPT_PATH}"
    end
    abort "Agent scaffold missing: #{Harnesses::SCAFFOLD_PATH}" unless File.file?(Harnesses::SCAFFOLD_PATH)

    file_prefix = "#{fields['run_stamp']}_#{fields['query']}" # as in a normal run
    filename = consolidated_filename(file_prefix, consolidator)
    unless bare_name?(filename)
      abort "Invalid run_stamp or query in #{reviews_dir}: #{fields.values_at('run_stamp', 'query').inspect}"
    end
    names = [nil, 'findings', 'meta'].map do |part|
      consolidated_filename(file_prefix, consolidator, part)
    end
    existing = names.select { |name| File.exist?(File.join(run_dir, name)) }
    unless existing.empty?
      listed = existing.map { |name| relative_path(File.join(run_dir, name)) }.join(', ')
      abort "Consolidated report already exists: #{listed}\n" \
        "Rename or delete #{existing.size == 1 ? 'it' : 'all of them'} to consolidate again with the " \
        'same model configuration.'
    end
    prompt = File.read(prompt_path, encoding: ENCODING)
    abort "Prompt copy is empty: #{prompt_path}" if prompt.empty?

    abort_unless_harnesses_installed([consolidator])

    # In the same key order as a normal run's front matter. project_root falls
    # back to the first report carrying a valid one, so a stray/older report
    # doesn't drop it.
    project_root = reports.lazy
      .filter_map { |report| normalized_project_root(report[2]['project_root']) }.first
    timestamp = fields['timestamp'].is_a?(Time) ? iso_timestamp(fields['timestamp']) : fields['timestamp']
    meta = {
      'role'          => fields['role'],
      'timestamp'     => timestamp,
      'query'         => fields['query'],
      'project_root'  => project_root,
      'prompt_file'   => fields['prompt_file'],
      'config_file'   => fields['config_file'],
      'config_source' => fields['config_source'],
      'run_stamp'     => fields['run_stamp'],
    }.compact

    puts_paths(relative_path(config_path), prompt_path, run_dir)
    puts "\nConfigured Consolidator Agent:\n  #{agent_descriptor(consolidator)}"
    puts_ps_hint
    puts "\nConsolidation Report (in #{relative_path(run_dir)}, " \
      "from #{reports.size} review#{'s' unless reports.size == 1}):"
    analysts, consolidations = read_run_file(run_dir)
    failures = missing_agents(config, reports, analysts)
    record_consolidation_command = consolidation_command_recorder(run_dir)
    pool = WorkerPool.new(grace: INTERRUPT_GRACE_SECONDS)
    pool.trap_signals
    full_config_path = consolidate_full_config_path(config_path, meta['config_source'])
    entry = run_and_show_consolidation(pool, consolidator, prompt, run_dir, file_prefix,
      meta: meta, prompt_path: relative_path(prompt_path), full_config_path: full_config_path,
      failures: failures, analyst_runs: analysts || [], on_command: record_consolidation_command)
    # Added to the run's run.json. Without one (deleted, or unreadable),
    # none is written: a total covering only this consolidation would
    # pass for the run's.
    if analysts
      write_run_file(run_dir, analysts, consolidations + [entry])
    else
      warn "No readable #{RUN_FILENAME} in #{relative_path(run_dir)}, " \
        "so this consolidation won't be recorded in one"
    end
    puts_consolidation_status(entry['ok'])
    exit(entry['ok'] ? 0 : 1)
  rescue Interrupt
    exit_interrupted(pool, on_command: record_consolidation_command)
  end

  # For --consolidate: returns a main-thread callback that appends a
  # consolidation command entry to run_dir's commands.json, or warns up
  # front and returns nil when commands.json is missing, unreadable, or
  # invalid (never creating or overwriting a bad file).
  module_function def consolidation_command_recorder(run_dir)
    status, payload = read_commands_file(run_dir)
    case status
    when :ok
      command_warnings = []
      cmd_analysts = payload['analysts'].dup
      cmd_consolidations = payload['consolidations'].dup
      cmd_extra = payload.except('analysts', 'consolidations')
      ->(entry) do
        cmd_consolidations << entry if entry
        write_commands_file(run_dir, cmd_analysts, cmd_consolidations,
          extra: cmd_extra, warned: command_warnings)
      end
    when :missing
      warn "No #{COMMANDS_FILENAME} in #{relative_path(run_dir)}, " \
        "so this consolidation won't be recorded in one"
      nil
    when :unreadable
      warn "Could not read #{relative_path(File.join(run_dir, COMMANDS_FILENAME))} " \
        "(#{payload}), so this consolidation won't be recorded in it"
      nil
    when :invalid
      warn "Invalid #{relative_path(File.join(run_dir, COMMANDS_FILENAME))} " \
        "(#{payload}), so this consolidation won't be recorded in it"
      nil
    end
  end

  # The parsed YAML of config_path, aborting if it isn't valid YAML.
  module_function def load_config(config_path)
    YAML.safe_load_file(config_path)
  rescue Psych::Exception => e
    abort "Invalid YAML in #{config_path}: #{e.message}"
  end

  # Prints the paths a run, or --consolidate, works with; config is the
  # Config line's text.
  module_function def puts_paths(config, prompt_path, run_dir)
    puts "Working Dir: #{Dir.pwd}"
    puts "Config:      #{config}"
    puts "Prompt:      #{relative_path(prompt_path)}"
    puts "Run Dir:     #{relative_path(run_dir)}"
  end

  # Runs consolidator in pool, as the only agent it has running (options
  # are run_consolidation's), prints its result row and any warnings, and
  # returns its run.json entry (see run_entry).
  module_function def run_and_show_consolidation(pool, consolidator, prompt, run_dir, file_prefix,
    on_command: nil, **options)
    pool.start do
      timed do
        run_consolidation(consolidator, prompt, run_dir, file_prefix,
          pool:       pool,
          on_command: (pool.method(:report_command) if on_command),
          **options)
      end
    end
    (label, ok, detail, usage, meta_name, warnings, next_prompt_name, proposed_command), elapsed =
      pool.collect(on_spawn: method(:puts_spawned), on_command: on_command).first
    puts format_result_table([[label, ok, detail, elapsed, usage]])
    puts warning_lines(warnings)
    if ok && next_prompt_name
      puts "  Recommended next prompt: #{relative_path(File.join(run_dir, next_prompt_name))}"
    end
    puts "  Proposed command:\n#{proposed_command}" if ok && proposed_command
    run_entry(consolidator, ok, detail, elapsed, usage, meta_report: meta_name,
      recommended_next_prompt: next_prompt_name, warnings: warnings)
  end

  # True if name is a plain file name: no directory part or null byte, and
  # not empty, "." or "..".
  # Applied to every front matter value that becomes part of a path, so a
  # crafted report can't make --consolidate read or write outside the run
  # dir.
  module_function def bare_name?(name)
    name.is_a?(String) && !name.include?("\0") && !['', '.', '..'].include?(name) &&
      File.basename(name) == name
  end

  # A failed agent's reason as the consolidator is told it: its error, then
  # any warnings about the agent, since they may be why it failed.
  module_function def failure_with_warnings(detail, warnings)
    [detail, *Array(warnings).map { |warning| "warning: #{warning}" }].join('; ')
  end

  # What --consolidate tells the consolidator about an agent without a
  # report when run.json doesn't record that it failed.
  MISSING_REPORT_REASON =
    'reason not recorded (it may have failed, been interrupted, or had its report removed)'

  # For --consolidate: the config copy's agents that have no report, as
  # [label, reason] pairs, as a run tells its consolidator. The
  # reason is the error and warnings run.json records for the agent's
  # failure (analyst_runs: its analyst entries); else it isn't known,
  # and needn't be a failure: the run may have been interrupted, or a
  # report removed. An agent the config copy gives an unknown harness is
  # still listed: it needs no known harness to be labeled, and the config may
  # come from a newer version. Every released version validated the agents
  # before writing the copy, so each is a mapping giving provider and model
  # as strings, and its harness too, except in a 0.1.0 run's copy, whose
  # agents all ran under pi (Harnesses.name_of reads a missing harness as
  # pi's).
  module_function def missing_agents(config, reports, analyst_runs = [])
    agents = config['agents'].is_a?(Array) ? config['agents'] : []
    present = reports.map(&:first)
    agents.each_with_index.filter_map do |agent, i|
      label = agent_descriptor(agent, i + 1)
      next if present.include?(label)

      [label, recorded_failure(agent, i + 1, analyst_runs) || MISSING_REPORT_REASON]
    end
  end

  # The reason run.json records for the failure of agent (the config
  # entry at 1-based index), with its warnings, or nil if none is recorded.
  module_function def recorded_failure(agent, index, analyst_runs)
    run = Array(analyst_runs).find do |entry|
      entry.is_a?(Hash) && entry['agent_index'] == index && entry['ok'] == false &&
        entry.values_at('provider', 'model') == agent.values_at('provider', 'model') &&
        Harnesses.name_of(entry) == Harnesses.name_of(agent)
    end
    return nil unless run && run['error'].is_a?(String)

    failure_with_warnings(run['error'], Array(run['warnings']).grep(String))
  end

  # Checked up front, before any run dir is created or model called: the
  # executable of every harness the config entries use (validated ones, so
  # each harness is known).
  module_function def abort_unless_harnesses_installed(entries)
    harnesses = entries.map { |entry| Harnesses.class_for(entry) }.uniq
    missing = harnesses.reject { |harness| executable_on_path?(harness.executable) }
    return if missing.empty?

    lines = missing.map do |harness|
      exe = harness.executable
      qualifier = exe == harness::NAME ? '' : " (for harness `#{harness::NAME}`)"
      "#{exe} executable not found#{qualifier}; is `#{exe}` installed and on your PATH?"
    end
    abort <<~MESSAGE
      #{lines.join("\n")}
      See "Prerequisites" in #{File.join(PROJECT_ROOT, 'README.md')}
    MESSAGE
  end

  # After Ctrl-C (or another signal WorkerPool#trap_signals traps):
  # flushes any queued command entries, stops pool's agents, if any,
  # flushes again once workers have joined, and dies by the signal.
  module_function def exit_interrupted(pool, on_command: nil)
    report = -> do
      warn "\nInterrupted."
    rescue IOError, SystemCallError
      nil # e.g. the terminal hung up
    end
    if pool
      if on_command
        pool.drain_commands { |entry| on_command.call(entry) }
        on_command.call(nil)
      end
      pool.shutdown(&report)
      pool.drain_commands { |entry| on_command.call(entry) } if on_command
      pool.exit_by_signal
    else # before any agent started; only a Ctrl-C can get here
      report.call
      WorkerPool.exit_by_signal('INT')
    end
  end
end
