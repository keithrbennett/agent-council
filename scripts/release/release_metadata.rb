# frozen_string_literal: true

require 'pathname'

module AgentCouncil
  module Release
    def self.abort_with(message)
      warn "ERROR: #{message}"
      exit 1
    end

    module ReleaseMetadata
      ROOT = Pathname.new(__dir__).join('../..').expand_path
      VERSION_FILE = 'lib/agent_council/version.rb'
      NOTES_FILE = 'RELEASE_NOTES.md'

      # Shape check: at least MAJOR.MINOR.PATCH, dot-separated. Gem::Version does the rest.
      VERSION_PATTERN = /\A\d+\.\d+\.\d+(?:\.[0-9A-Za-z]+)*\z/
      VERSION_LINE = /^([ \t]*VERSION[ \t]*=[ \t]*)(['"])([^'"\r\n]+)\2/

      # Matches either "## Unreleased" (with optional trailing annotation) or
      # "## 0.4.0 (unreleased)" / "## v0.4.0 (unreleased)".
      UNRELEASED_HEADING =
        /^## (?:Unreleased(?:[ \t]+(?<annotation>[^\r\n]*?))?|[^\s\r\n]+[ \t]+\(unreleased\))[ \t]*\r?$/i
      VERSIONED_UNRELEASED_HEADING = /^## v?(?<version>[^\s\r\n]+)[ \t]+\(unreleased\)[ \t]*\r?$/i
      DATED_RELEASE_HEADING =
        /^## v?(?<version>\d+\.\d+\.\d+(?:\.[0-9A-Za-z]+)*)[ \t]+\(\d{4}-\d{2}-\d{2}\)(?:[ \t]+[^\r\n]*)?\r?$/
      SECTION_HEADING = /^##(?:[ \t]|$)/
      UNRELEASED_PLACEHOLDER = '_No entries yet._'
      RELEASE_GEM_DIR = Pathname.new('pkg/release').freeze

      # A fenced code block, possibly starting in a list item. As in Markdown, an unclosed one
      # runs to the end of the file, and only a tilde fence allows backticks after the marker.
      FENCED_CODE = /
        ^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*
        (?<fence>(?<mark>`)`{2,}(?=[^`\n]*$)|(?<mark>~)~{2,})[^\n]*(?:\n|\z)
        (?<body>.*?)
        (?:^[ \t]*\k<fence>\k<mark>*[ \t]*\r?$|\z)
      /mx
      # As in Markdown, a comment that starts a line runs to "-->" or, if unterminated, to the
      # end of the file. One that starts mid-line must close before the next blank line, so a
      # literal `<!--` in prose does not hide the sections after it.
      HTML_COMMENT =
        /^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*<!--.*?(?:-->|\z)|<!--(?:(?!\n[ \t]*\r?\n).)*?-->/m
      # One alternation, so whichever construct opens first wins (a comment marker inside a
      # code block is code, and a fence inside a comment is a comment).
      CODE_OR_COMMENT = /#{FENCED_CODE}|#{HTML_COMMENT}/

      def self.release_gem_path(version)
        RELEASE_GEM_DIR.join("agent-council-#{version}.gem")
      end

      # A version is valid only if RubyGems accepts it AND Gem::Version#to_s reproduces it
      # verbatim. #to_s is what `gem build` uses for the built gem's filename, so this ensures
      # the artifact filename matches our VERSION string and release tag.
      def self.valid_version?(version)
        return false unless version.is_a?(String)
        return false unless version.match?(VERSION_PATTERN) && Gem::Version.correct?(version)

        Gem::Version.new(version).to_s == version
      end

      def self.version_from(source)
        matches = source.lines.filter_map { |line| line.match(VERSION_LINE) }
        return matches.first[3] if matches.one?

        nil
      end

      def self.replace_version(source, version)
        source.sub(VERSION_LINE) do
          match = Regexp.last_match
          "#{match[1]}#{match[2]}#{version}#{match[2]}"
        end
      end

      # Matches a finalized, dated release heading for `version`,
      # e.g. "## 0.4.0 (2026-12-01)" or "## v0.4.0 (2026-12-01)".
      def self.release_heading?(source, version)
        mask_code_and_comments(source).match?(release_heading_pattern(version))
      end

      # The character index of the finalized, dated heading for the version, or nil if absent.
      def self.release_heading_index(notes, version)
        mask_code_and_comments(notes).index(release_heading_pattern(version))
      end

      def self.unreleased_heading_matches(source)
        mask_code_and_comments(source).to_enum(:scan, UNRELEASED_HEADING).map { Regexp.last_match }
      end

      def self.unreleased_headings(source)
        unreleased_heading_matches(source).map do |match|
          source[match.begin(0)...match.end(0)].chomp("\r")
        end
      end

      def self.release_section_content?(source, version)
        lines = mask_code_and_comments(source).lines
        pattern = release_heading_pattern(version)
        heading_index = lines.index { |line| line.match?(pattern) }
        return false unless heading_index

        content = lines[(heading_index + 1)..] || []
        section = content.take_while { |line| !line.match?(SECTION_HEADING) }
        section.any? { |line| substantive_line?(line) }
      end

      # The versions of the finalized, dated release headings, as Gem::Versions.
      def self.released_versions(source)
        mask_code_and_comments(source).lines.filter_map do |line|
          match = line.match(DATED_RELEASE_HEADING)
          next unless match && valid_version?(match[:version])

          Gem::Version.new(match[:version])
        end
      end

      def self.latest_released_version(source)
        released_versions(source).max
      end

      def self.unreleased_content?(source)
        lines = mask_code_and_comments(source).lines
        lines.each_with_index.any? do |line, idx|
          next false unless line.match?(UNRELEASED_HEADING)

          content = lines[(idx + 1)..] || []
          section = content.take_while { |l| !l.match?(SECTION_HEADING) }
          section.any? { |l| substantive_line?(l) }
        end
      end

      # Overwrites text in which a "##" line is not a heading, one character for another so
      # that positions still apply to the original. Code becomes "x"s, since it counts as
      # notes; comments and empty code blocks become blank.
      def self.mask_code_and_comments(notes)
        notes.gsub(CODE_OR_COMMENT) do |text|
          has_code = Regexp.last_match[:body]&.match?(/\S/)
          text.gsub(/\S/, has_code ? 'x' : ' ')
        end
      end

      def self.substantive_line?(line)
        stripped = line.strip
        !stripped.empty? && stripped != UNRELEASED_PLACEHOLDER
      end
      private_class_method :substantive_line?

      def self.release_heading_pattern(version)
        /^## v?#{Regexp.escape(version)}[ \t]+\(\d{4}-\d{2}-\d{2}\)(?:[ \t]+[^\r\n]*)?\r?$/
      end
      private_class_method :release_heading_pattern
    end
  end
end
