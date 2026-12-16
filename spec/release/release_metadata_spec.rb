# frozen_string_literal: true

require 'spec_helper'
require_relative '../../scripts/release/release_metadata'

RSpec.describe AgentCouncil::Release::ReleaseMetadata do
  describe '.release_gem_path' do
    it 'returns the relative path under pkg/release/' do
      expect(described_class.release_gem_path('0.4.0'))
        .to eq(Pathname.new('pkg/release/agent-council-0.4.0.gem'))
    end
  end

  describe '.valid_version?' do
    it 'accepts standard and RubyGems prerelease versions' do
      %w[0.4.0 1.2.3 0.4.0.pre 0.4.0.pre.1 1.0.0.rc1].each do |ver|
        expect(described_class.valid_version?(ver)).to be(true), "expected #{ver} to be valid"
      end
    end

    it 'rejects invalid, non-string, or RubyGems-rewritten versions' do
      [nil, '', '0.4', 'v0.4.0', '0.4.0-rc.1', '0.4.0+build.1', '0.4.0 '].each do |ver|
        expect(described_class.valid_version?(ver)).to be(false), "expected #{ver.inspect} to be invalid"
      end
    end
  end

  describe '.version_from and .replace_version' do
    let(:source) do
      <<~RUBY
        # frozen_string_literal: true

        module AgentCouncil
          VERSION = '0.4.0.pre'
        end
      RUBY
    end

    it 'extracts the single VERSION constant' do
      expect(described_class.version_from(source)).to eq('0.4.0.pre')
    end

    it 'returns nil when VERSION is missing or duplicated' do
      expect(described_class.version_from("module AgentCouncil\nend\n")).to be_nil
      expect(described_class.version_from("VERSION = '0.1.0'\nVERSION = '0.2.0'\n")).to be_nil
    end

    it 'replaces VERSION while preserving formatting and quotes' do
      updated = described_class.replace_version(source, '0.4.0')
      expect(updated).to include("  VERSION = '0.4.0'\n")
    end
  end

  describe '.release_heading?' do
    it 'matches finalized headings with a date' do
      notes = "# Release Notes\n\n## 0.4.0 (2026-12-01)\n\n- Changes\n"
      expect(described_class.release_heading?(notes, '0.4.0')).to be(true)
    end

    it 'does not match headings still marked (unreleased) or undated headings' do
      expect(described_class.release_heading?("# Release Notes\n\n## 0.4.0 (unreleased)\n", '0.4.0'))
        .to be(false)
      expect(described_class.release_heading?("# Release Notes\n\n## 0.4.0\n", '0.4.0'))
        .to be(false)
    end

    it 'does not match a prefix of a prerelease version' do
      notes = "# Release Notes\n\n## 0.4.0.pre.1 (2026-12-01)\n"
      expect(described_class.release_heading?(notes, '0.4.0')).to be(false)
    end
  end

  describe '.release_heading_index' do
    it 'returns the character index of the finalized heading, ignoring comments and fenced code' do
      notes = "# Release Notes\n\n<!--\n## 0.4.0 (2026-12-01)\n-->\n\n" \
              "```markdown\n## 0.4.0 (2026-12-01)\n```\n\n## 0.4.0 (2026-12-01)\n"
      index = described_class.release_heading_index(notes, '0.4.0')
      expect(notes[index..]).to eq("## 0.4.0 (2026-12-01)\n")
    end

    it 'returns nil when no finalized heading exists' do
      expect(described_class.release_heading_index("# Release Notes\n\n## 0.4.0 (unreleased)\n", '0.4.0'))
        .to be_nil
    end
  end

  describe '.unreleased_headings' do
    it 'returns original unreleased headings outside comments and fenced code' do
      notes = "# Release Notes\n\n<!--\n## Unreleased\n-->\n\n" \
              "~~~\n## Unreleased\n~~~\n\n## 0.4.0 (unreleased) <!-- note -->\n"
      expect(described_class.unreleased_headings(notes)).to eq(['## 0.4.0 (unreleased) <!-- note -->'])
    end
  end

  describe 'code and comment masking' do
    it 'ignores headings in fenced code and comments for section and unreleased content checks' do
      notes = <<~MD
        # Release Notes

        ```markdown
        ## Unreleased

        - Fake pending item.

        ## 0.4.0 (2026-12-01)

        - Fake release item.
        ```

        ## 0.4.0 (2026-12-01)

        <!--
        - Commented-out note.
        -->

        ## 0.3.0 (2026-11-20)

        - Real older note.
      MD

      expect(described_class.unreleased_content?(notes)).to be(false)
      expect(described_class.release_section_content?(notes, '0.4.0')).to be(false)
      expect(described_class.released_versions(notes))
        .to eq([Gem::Version.new('0.4.0'), Gem::Version.new('0.3.0')])
    end

    it 'does not truncate a release section at a ## line inside a fenced code block' do
      notes = <<~MD
        # Release Notes

        ## 0.4.0 (2026-12-01)

        ```markdown
        ## Example Heading
        ```

        ## 0.3.0 (2026-11-20)
      MD

      expect(described_class.release_section_content?(notes, '0.4.0')).to be(true)
    end

    it 'handles unclosed fences, fences inside comments, indented comments, and mid-line comments' do
      unclosed_fence = "# Notes\n\n```md\n## 0.4.0 (2026-12-01)\n"
      expect(described_class.release_heading?(unclosed_fence, '0.4.0')).to be(false)

      fence_in_comment = "# Notes\n\n<!--\n```\n-->\n\n## 0.4.0 (2026-12-01)\n"
      expect(described_class.release_heading?(fence_in_comment, '0.4.0')).to be(true)

      indented_comment = "# Notes\n\n    <!--\n## 0.4.0 (2026-12-01)\n\n-->\n"
      expect(described_class.release_heading?(indented_comment, '0.4.0')).to be(false)

      midline_unclosed = "# Notes\n\nProse with <!-- literal\n\n## 0.4.0 (2026-12-01)\n"
      expect(described_class.release_heading?(midline_unclosed, '0.4.0')).to be(true)
    end
  end

  describe '.release_section_content?' do
    it 'returns true when the release section has non-blank lines' do
      notes = "# Release Notes\n\n## 0.4.0 (2026-12-01)\n\n- Added release helpers.\n"
      expect(described_class.release_section_content?(notes, '0.4.0')).to be(true)
    end

    it 'returns false when the release section is empty, placeholder-only, or missing' do
      empty_notes = "# Release Notes\n\n## 0.4.0 (2026-12-01)\n\n## 0.3.0 (2026-11-20)\n\n- Older.\n"
      placeholder_notes =
        "# Release Notes\n\n## 0.4.0 (2026-12-01)\n\n_No entries yet._\n\n## 0.3.0 (2026-11-20)\n"
      expect(described_class.release_section_content?(empty_notes, '0.4.0')).to be(false)
      expect(described_class.release_section_content?(placeholder_notes, '0.4.0')).to be(false)
      expect(described_class.release_section_content?(empty_notes, '0.5.0')).to be(false)
    end
  end

  describe '.released_versions' do
    it 'returns every dated release version, prereleases included, in file order' do
      notes = "# Release Notes\n\n## Unreleased\n\n## 0.4.0.pre.1 (2026-11-25)\n\n" \
              "## v0.3.0 (2026-11-20) (Breaking)\n\n## 0.2.0 (2026-11-19)\n"
      expected = %w[0.4.0.pre.1 0.3.0 0.2.0].map { |version| Gem::Version.new(version) }
      expect(described_class.released_versions(notes)).to eq(expected)
    end
  end

  describe '.latest_released_version' do
    it 'returns the highest dated release version' do
      notes = "# Release Notes\n\n## 0.4.0 (unreleased)\n\n## 0.3.0 (2026-11-20)\n\n## 0.2.0 (2026-11-19)\n"
      expect(described_class.latest_released_version(notes)).to eq(Gem::Version.new('0.3.0'))
    end

    it 'returns nil when no dated release headings exist' do
      expect(described_class.latest_released_version("# Release Notes\n\n## Unreleased\n")).to be_nil
    end
  end

  describe '.unreleased_content?' do
    it 'returns true when an unreleased section has content' do
      notes = "# Release Notes\n\n## Unreleased\n\n- Pending item\n\n## 0.3.0 (2026-11-20)\n"
      expect(described_class.unreleased_content?(notes)).to be(true)
    end

    it 'returns true when a versioned unreleased section has content' do
      notes = "# Release Notes\n\n## 0.4.0 (unreleased)\n\n- Pending item\n"
      expect(described_class.unreleased_content?(notes)).to be(true)
    end

    it 'returns true when a later unreleased heading has content even if an earlier one is empty' do
      notes = "# Release Notes\n\n## Unreleased\n\n## 0.5.0 (unreleased)\n\n- Pending item\n"
      expect(described_class.unreleased_content?(notes)).to be(true)
    end

    it 'returns false when the unreleased section is empty, placeholder-only, or absent' do
      empty_unreleased = "# Release Notes\n\n## Unreleased\n\n## 0.4.0 (2026-12-01)\n\n- Done\n"
      placeholder_unreleased =
        "# Release Notes\n\n## Unreleased\n\n_No entries yet._\n\n## 0.4.0 (2026-12-01)\n\n- Done\n"
      no_unreleased = "# Release Notes\n\n## 0.4.0 (2026-12-01)\n\n- Done\n"
      expect(described_class.unreleased_content?(empty_unreleased)).to be(false)
      expect(described_class.unreleased_content?(placeholder_unreleased)).to be(false)
      expect(described_class.unreleased_content?(no_unreleased)).to be(false)
    end
  end
end
