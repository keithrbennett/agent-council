# frozen_string_literal: true

module AgentCouncil
  module Release
    def self.abort_with(message)
      warn "ERROR: #{message}"
      exit 1
    end

    module ReleaseMetadata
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
        source.lines.any? { |line| line.match?(release_heading_pattern(version)) }
      end

      def self.release_section_content?(source, version)
        lines = source.lines
        pattern = release_heading_pattern(version)
        heading_index = lines.index { |line| line.match?(pattern) }
        return false unless heading_index

        content = lines[(heading_index + 1)..] || []
        section = content.take_while { |line| !line.match?(/^##(?:[ \t]|$)/) }
        section.any? { |line| !line.strip.empty? }
      end

      def self.latest_released_version(source)
        versions = source.lines.filter_map do |line|
          match = line.match(DATED_RELEASE_HEADING)
          next unless match && valid_version?(match[:version])

          Gem::Version.new(match[:version])
        end
        versions.max
      end

      def self.unreleased_content?(source)
        lines = source.lines
        lines.each_with_index.any? do |line, idx|
          next false unless line.match?(UNRELEASED_HEADING)

          content = lines[(idx + 1)..] || []
          section = content.take_while { |l| !l.match?(/^##(?:[ \t]|$)/) }
          section.any? { |l| !l.strip.empty? }
        end
      end

      def self.release_heading_pattern(version)
        /^## v?#{Regexp.escape(version)}[ \t]+\(\d{4}-\d{2}-\d{2}\)(?:[ \t]+[^\r\n]*)?\r?$/
      end
      private_class_method :release_heading_pattern
    end
  end
end
