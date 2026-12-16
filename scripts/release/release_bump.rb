# frozen_string_literal: true

require 'date'
require 'pathname'
require_relative 'release_metadata'

module AgentCouncil
  module Release
    class ReleaseBump
      ROOT = Pathname.new(__dir__).join('../..').expand_path

      def initialize(version, date: Date.today)
        @version = version.to_s
        @date = date
      end

      def call
        $stdout.sync = true
        Release.abort_with('Provide a version, for example: rake "release:bump[0.4.0]"') if @version.empty?
        unless ReleaseMetadata.valid_version?(@version)
          Release.abort_with("Invalid release version: #{@version}")
        end

        version_file = ROOT.join('lib/agent_council/version.rb')
        notes_file = ROOT.join('RELEASE_NOTES.md')
        version_source = version_file.read(encoding: 'UTF-8')
        notes_source = notes_file.read(encoding: 'UTF-8')

        current_version = ReleaseMetadata.version_from(version_source)
        Release.abort_with("Could not find exactly one VERSION assignment in #{version_file}") unless
          current_version
        unreleased_count = ReleaseMetadata.unreleased_headings(notes_source).size
        if unreleased_count.zero?
          Release.abort_with("No unreleased heading found in #{notes_file}")
        elsif unreleased_count > 1
          Release.abort_with("Found #{unreleased_count} unreleased headings in #{notes_file}; expected one")
        end
        Release.abort_with("Release notes already contain a heading for #{@version}") if
          ReleaseMetadata.release_heading?(notes_source, @version)
        verify_version_progression!(current_version, notes_source)

        updated_version = ReleaseMetadata.replace_version(version_source, @version)
        updated_notes = update_release_notes(notes_source)

        version_file.write(updated_version, encoding: 'UTF-8')
        notes_file.write(updated_notes, encoding: 'UTF-8')
        puts "Updated lib/agent_council/version.rb and RELEASE_NOTES.md for #{@version}."
        unless ReleaseMetadata.release_section_content?(updated_notes, @version)
          warn("WARNING: RELEASE_NOTES.md section for #{@version} is empty; add or consolidate notes " \
               '(e.g. from any prerelease sections) before running bin/pre-release-check.')
        end
        print_breaking_release_reminder(notes_source)
        print_next_steps
      end

      private def verify_version_progression!(current_version, notes_source)
        target = Gem::Version.new(@version)
        if ReleaseMetadata.valid_version?(current_version) && target < Gem::Version.new(current_version)
          Release.abort_with("Target version #{@version} is older than current VERSION #{current_version}.")
        end

        latest_released = ReleaseMetadata.latest_released_version(notes_source)
        return unless latest_released && target <= latest_released

        Release.abort_with(
          "Target version #{@version} must be newer than latest released version #{latest_released}."
        )
      end

      private def update_release_notes(notes_source)
        release_date = @date.strftime('%Y-%m-%d')
        prerelease = Gem::Version.new(@version).prerelease?
        placeholder = ReleaseMetadata::UNRELEASED_PLACEHOLDER

        cleaned = strip_placeholder_from_unreleased(notes_source)
        match = ReleaseMetadata.unreleased_heading_matches(cleaned).first
        return cleaned unless match

        heading = cleaned[match.begin(0)...match.end(0)]
        carriage_return = heading.end_with?("\r") ? "\r" : ''
        newline = "#{carriage_return}\n"
        replacement =
          if (versioned = heading.match(ReleaseMetadata::VERSIONED_UNRELEASED_HEADING))
            heading_version = versioned[:version]
            verify_heading_version!(heading_version, prerelease: prerelease)
            if prerelease
              "#{heading.chomp("\r")}#{newline}#{newline}#{placeholder}#{newline}#{newline}" \
                "## #{@version} (#{release_date})#{carriage_return}"
            else
              "## #{@version} (#{release_date})#{carriage_return}"
            end
          elsif (generic = heading.match(ReleaseMetadata::UNRELEASED_HEADING))
            annotation = generic[:annotation].to_s
            suffix = annotation.empty? ? '' : " #{annotation}"
            "## Unreleased#{newline}#{newline}#{placeholder}#{newline}#{newline}" \
              "## #{@version} (#{release_date})#{suffix}#{carriage_return}"
          else
            Release.abort_with("Unsupported unreleased heading in RELEASE_NOTES.md: #{heading.strip}")
          end

        cleaned.dup.tap { |text| text[match.begin(0)...match.end(0)] = replacement }
      end

      # Remove any placeholder line (plus one adjacent blank line) from the
      # unreleased section before moving its body under the new release heading,
      # preserving line endings and any surrounding blank lines elsewhere.
      private def strip_placeholder_from_unreleased(notes_source)
        lines = notes_source.lines
        masked_lines = ReleaseMetadata.mask_code_and_comments(notes_source).lines
        start_idx = masked_lines.index { |line| line.match?(ReleaseMetadata::UNRELEASED_HEADING) }
        return notes_source unless start_idx

        end_idx = ((start_idx + 1)...masked_lines.length)
          .find { |i| masked_lines[i].match?(ReleaseMetadata::SECTION_HEADING) } || masked_lines.length
        section = remove_placeholder_lines(
          lines[(start_idx + 1)...end_idx],
          masked_lines[(start_idx + 1)...end_idx]
        )
        (lines[0..start_idx] + section + lines[end_idx..]).join
      end

      private def remove_placeholder_lines(section, masked_section)
        result = []
        idx = 0
        while idx < section.length
          if masked_section[idx].strip == ReleaseMetadata::UNRELEASED_PLACEHOLDER
            if idx + 1 < section.length && section[idx + 1].strip.empty?
              idx += 2
            else
              result.pop if idx + 1 == section.length && result.last&.strip&.empty?
              idx += 1
            end
          else
            result << section[idx]
            idx += 1
          end
        end
        result
      end

      private def verify_heading_version!(heading_version, prerelease:)
        expected = prerelease ? @version[/\A\d+\.\d+\.\d+/] : @version
        return if heading_version == expected

        Release.abort_with(
          "Unreleased heading is for #{heading_version}, not #{@version}. " \
          "Update RELEASE_NOTES.md or bump #{heading_version}."
        )
      end

      # Breaking changes are allowed in a new major version or, while the major version is 0, in a
      # new minor version (as in 0.2.0). Compared with the latest dated release in RELEASE_NOTES.md
      # (for a stable version, the latest stable one), so finalizing 0.10.0 after 0.10.0.pre.N
      # still gets the reminder, but 0.10.0.pre.2 after 0.10.0.pre.1 does not.
      private def print_breaking_release_reminder(notes_source)
        baseline = breaking_release_baseline(notes_source)
        target = Gem::Version.new(@version)
        return unless baseline && (breaking_key(target) <=> breaking_key(baseline)).positive?

        kind = target.segments.first > baseline.segments.first ? 'major' : 'minor'
        puts
        line = breaking_key(target).join('.')
        puts "NOTE: #{@version} is in a new #{kind} version, #{line}, since #{baseline}, so it may carry " \
             'breaking changes.'
        puts '  Before committing, make sure RELEASE_NOTES.md describes any breaking changes since'
        puts "  #{baseline}, with migration notes for users."
      end

      private def breaking_release_baseline(notes_source)
        released = ReleaseMetadata.released_versions(notes_source)
        released = released.reject(&:prerelease?) unless Gem::Version.new(@version).prerelease?
        released.max
      end

      # The leading version segments a breaking release increases: [major], or [0, minor] in 0.x.
      private def breaking_key(version)
        segments = version.release.segments
        segments.first.zero? ? segments.first(2) : segments.first(1)
      end

      private def print_next_steps
        puts
        puts 'Next steps:'
        puts '  git --no-pager diff lib/agent_council/version.rb RELEASE_NOTES.md'
        puts '  git add lib/agent_council/version.rb RELEASE_NOTES.md  # plus any docs you changed'
        puts "  git commit -m 'Release version #{@version}'"
        puts '  git push origin main'
        puts '  bin/pre-release-check'
      end
    end
  end
end
