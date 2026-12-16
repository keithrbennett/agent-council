# frozen_string_literal: true

require_relative 'release_metadata'

module AgentCouncil
  module Release
    # Starts development on the next version after a release: bumps VERSION to the next patch
    # prerelease (e.g. 0.11.0 -> 0.11.1.pre) so local builds are distinct from the released gem,
    # and adds an '(unreleased)' heading at the top of RELEASE_NOTES.md.
    class ReleaseStartNext
      def initialize(root: ReleaseMetadata::ROOT)
        @root = root
      end

      def call
        version_source = read(ReleaseMetadata::VERSION_FILE)
        notes = read(ReleaseMetadata::NOTES_FILE)

        current, reusable_unreleased = verify_ready!(version_source, notes)
        next_release = next_patch_version(current)
        next_version = "#{next_release}.pre"

        updated_notes = update_notes(notes, current, next_release, reusable_unreleased)

        write_updates(version_source, next_version, notes, updated_notes)

        puts "Updated #{ReleaseMetadata::VERSION_FILE} to #{next_version} and set " \
             "'## #{next_release} (unreleased)' in #{ReleaseMetadata::NOTES_FILE}."
        print_next_steps(next_version)
      end

      private def update_notes(notes, current, next_release, reusable_unreleased)
        heading_index = ReleaseMetadata.release_heading_index(notes, current)
        placeholder = ReleaseMetadata::UNRELEASED_PLACEHOLDER
        if reusable_unreleased
          heading = notes[reusable_unreleased.begin(0)...reusable_unreleased.end(0)]
          carriage_return = heading.end_with?("\r") ? "\r" : ''
          newline = "#{carriage_return}\n"
          if notes[reusable_unreleased.end(0)...heading_index].match?(/\A\s*\z/)
            notes.dup.tap do |text|
              text[reusable_unreleased.begin(0)...heading_index] =
                "## #{next_release} (unreleased)#{newline * 2}#{placeholder}#{newline * 2}"
            end
          else
            notes.dup.tap do |text|
              text[reusable_unreleased.begin(0)...reusable_unreleased.end(0)] =
                "## #{next_release} (unreleased)#{carriage_return}"
            end
          end
        else
          newline = notes[heading_index..].match?(/\A[^\n]*\r\n/) ? "\r\n" : "\n"
          notes.dup.insert(
            heading_index,
            "## #{next_release} (unreleased)#{newline * 2}#{placeholder}#{newline * 2}"
          )
        end
      end

      # Best-effort rollback of written files on failure so a rerun works cleanly; warns if a
      # restore itself fails so the user knows to restore from git.
      private def write_updates(version_source, next_version, original_notes, updated_notes)
        written = [[ReleaseMetadata::VERSION_FILE, version_source]]
        write(ReleaseMetadata::VERSION_FILE, ReleaseMetadata.replace_version(version_source, next_version))
        written << [ReleaseMetadata::NOTES_FILE, original_notes]
        write(ReleaseMetadata::NOTES_FILE, updated_notes)
      rescue
        written.reverse_each { |path, content| restore_quietly(path, content) }
        raise
      end

      private def restore_quietly(path, content)
        return if @root.join(path).binread == content.b

        write(path, content)
      rescue => e
        warn "WARNING: Failed to restore #{path}: #{e.message}. Restore it from git."
      end

      private def verify_ready!(version_source, notes)
        current = ReleaseMetadata.version_from(version_source)
        unless current && ReleaseMetadata.valid_version?(current)
          Release.abort_with(
            "#{ReleaseMetadata::VERSION_FILE} does not have exactly one valid VERSION assignment"
          )
        end
        parsed = Gem::Version.new(current)
        Release.abort_with("Current VERSION #{current} is already a prerelease.") if parsed.prerelease?
        unless parsed.segments.size == 3
          Release.abort_with(
            "Current VERSION #{current} must have exactly three segments (MAJOR.MINOR.PATCH)."
          )
        end
        heading_index = ReleaseMetadata.release_heading_index(notes, current)
        unless heading_index
          Release.abort_with("#{ReleaseMetadata::NOTES_FILE} has no finalized heading for #{current}. " \
                             'Release it before starting the next version.')
        end
        latest = ReleaseMetadata.latest_released_version(notes)
        unless latest == parsed
          Release.abort_with("Current VERSION #{current} is not the latest release in " \
                             "#{ReleaseMetadata::NOTES_FILE} (#{latest}).")
        end

        unreleased = ReleaseMetadata.unreleased_heading_matches(notes)
        reusable = nil
        if unreleased.any?
          reusable = reusable_unreleased_match(notes, unreleased, heading_index)
          unless reusable
            Release.abort_with("#{ReleaseMetadata::NOTES_FILE} already has an unreleased heading.")
          end
        end

        [current, reusable]
      end

      # A final `release:bump` over a generic `## Unreleased` heading leaves that heading
      # (with only the placeholder) above the new release. Allow `start_next` to rename it
      # to `## <next> (unreleased)` as long as it is the only unreleased heading, sits above
      # the current release, has no annotation, and has no substantive content yet.
      private def reusable_unreleased_match(notes, unreleased_matches, heading_index)
        return nil unless unreleased_matches.one?

        match = unreleased_matches.first
        return nil unless match.begin(0) < heading_index

        heading = notes[match.begin(0)...match.end(0)]
        return nil unless heading.match?(/\A## Unreleased[ \t]*\r?\z/i)
        return nil if ReleaseMetadata.mask_code_and_comments(notes)[match.end(0)...heading_index]
          .match?(ReleaseMetadata::SECTION_HEADING)
        return nil if ReleaseMetadata.unreleased_content?(notes)

        match
      end

      private def next_patch_version(version)
        major, minor, patch = Gem::Version.new(version).segments
        "#{major}.#{minor}.#{patch + 1}"
      end

      private def print_next_steps(next_version)
        puts <<~TEXT

          Next steps (see RELEASING.md):
            git --no-pager diff
            git add -u
            git commit -m 'Start development on #{next_version}'
            git push origin main
        TEXT
      end

      # Binary, so that line endings are kept on every platform.
      private def read(path) = @root.join(path).binread.force_encoding(Encoding::UTF_8)
      private def write(path, content) = @root.join(path).binwrite(content)
    end
  end
end
