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
        unreleased_count = notes_source.scan(ReleaseMetadata::UNRELEASED_HEADING).size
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

        notes_source.sub(ReleaseMetadata::UNRELEASED_HEADING) do |heading|
          outer_match = Regexp.last_match
          carriage_return = heading.end_with?("\r") ? "\r" : ''
          newline = "#{carriage_return}\n"
          if (versioned = heading.match(ReleaseMetadata::VERSIONED_UNRELEASED_HEADING))
            heading_version = versioned[:version]
            verify_heading_version!(heading_version, prerelease: prerelease)
            if prerelease
              "#{heading.chomp("\r")}#{newline}#{newline}## #{@version} (#{release_date})#{carriage_return}"
            else
              "## #{@version} (#{release_date})#{carriage_return}"
            end
          else
            annotation = outer_match[:annotation].to_s
            suffix = annotation.empty? ? '' : " #{annotation}"
            "## Unreleased#{newline}#{newline}## #{@version} (#{release_date})#{suffix}#{carriage_return}"
          end
        end
      end

      private def verify_heading_version!(heading_version, prerelease:)
        expected = prerelease ? @version[/\A\d+\.\d+\.\d+/] : @version
        return if heading_version == expected

        Release.abort_with(
          "Unreleased heading is for #{heading_version}, not #{@version}. " \
          "Update RELEASE_NOTES.md or bump #{heading_version}."
        )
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
