# frozen_string_literal: true

require 'spec_helper'
require 'date'
require 'fileutils'
require 'pathname'
require 'tmpdir'
require_relative '../../scripts/release/release_bump'

RSpec.describe AgentCouncil::Release::ReleaseBump do
  let(:tmp_root) { Pathname.new(Dir.mktmpdir('agent-council-release-bump')) }
  let(:version_file) { tmp_root.join('lib/agent_council/version.rb') }
  let(:notes_file) { tmp_root.join('RELEASE_NOTES.md') }
  let(:release_date) { Date.new(2026, 12, 1) }

  before do
    FileUtils.mkdir_p(version_file.dirname)
    version_file.write(<<~RUBY)
      # frozen_string_literal: true

      module AgentCouncil
        VERSION = '0.4.0.pre'
      end
    RUBY
    stub_const('AgentCouncil::Release::ReleaseBump::ROOT', tmp_root)
  end

  after { FileUtils.remove_entry(tmp_root) }

  it 'finalizes a versioned "(unreleased)" heading with the release date' do
    notes_file.write(<<~MD)
      # Release Notes

      ## 0.4.0 (unreleased)

      - Added agent-council-ps.

      ## 0.3.0 (2026-11-20)

      - Added Codex harness.
    MD

    expect { described_class.new('0.4.0', date: release_date).call }
      .to output(/Updated lib\/agent_council\/version\.rb and RELEASE_NOTES\.md for 0\.4\.0/).to_stdout

    expect(version_file.read).to include("VERSION = '0.4.0'")
    expect(notes_file.read).to include("## 0.4.0 (2026-12-01)\n\n- Added agent-council-ps.")
    expect(notes_file.read).not_to include('(unreleased)')
  end

  it 'inserts a dated version heading below "## Unreleased" and carries annotations' do
    notes_file.write(<<~MD)
      # Release Notes

      ## Unreleased (Breaking)

      - Added release helpers…

      ## 0.3.0 (2026-11-20)
    MD

    expect { described_class.new('0.4.0', date: release_date).call }.to output.to_stdout

    expect(version_file.read).to include("VERSION = '0.4.0'")
    expect(notes_file.read)
      .to include("## Unreleased\n\n_No entries yet._\n\n## 0.4.0 (2026-12-01) (Breaking)\n\n- Added")
  end

  it 'strips a leftover placeholder from the finalized release section' do
    notes_file.write(<<~MD)
      # Release Notes

      ## Unreleased

      _No entries yet._

      - Added feature.

      ## 0.3.0 (2026-11-20)
    MD

    expect { described_class.new('0.4.0', date: release_date).call }.to output.to_stdout

    expect(notes_file.read).to eq(<<~MD)
      # Release Notes

      ## Unreleased

      _No entries yet._

      ## 0.4.0 (2026-12-01)

      - Added feature.

      ## 0.3.0 (2026-11-20)
    MD
  end

  it 'leaves one blank line when finalizing a placeholder-only unreleased section' do
    notes_file.write(<<~MD)
      # Release Notes

      ## 0.4.0 (unreleased)

      _No entries yet._

      ## 0.4.0.pre.1 (2026-11-30)

      - Added agent-council-ps.
    MD

    expect { described_class.new('0.4.0', date: release_date).call }
      .to output(/Updated/).to_stdout
      .and output(/WARNING: RELEASE_NOTES\.md section for 0\.4\.0 is empty/).to_stderr

    expect(notes_file.read).to eq(<<~MD)
      # Release Notes

      ## 0.4.0 (2026-12-01)

      ## 0.4.0.pre.1 (2026-11-30)

      - Added agent-council-ps.
    MD
  end

  it 'handles a placeholder at EOF, CRLF line endings, and preserves extra blank lines elsewhere' do
    notes_file.write(
      "# Release Notes\r\n\r\n## Unreleased\r\n\r\n_No entries yet._\r\n\r\n- A\r\n\r\n\r\n- B\r\n"
    )
    expect { described_class.new('0.4.0', date: release_date).call }.to output.to_stdout
    expect(notes_file.read).to eq(
      "# Release Notes\r\n\r\n## Unreleased\r\n\r\n_No entries yet._\r\n\r\n" \
      "## 0.4.0 (2026-12-01)\r\n\r\n- A\r\n\r\n\r\n- B\r\n"
    )

    notes_file.write("# Release Notes\n\n## 0.4.0 (unreleased)\n\n_No entries yet._\n")
    expect { described_class.new('0.4.0', date: release_date).call }
      .to output.to_stdout
      .and output(/WARNING/).to_stderr
    expect(notes_file.read).to eq("# Release Notes\n\n## 0.4.0 (2026-12-01)\n")

    notes_file.write("# Release Notes\n\n## Unreleased\n\n_No entries yet._\n- Adjacent bullet.\n")
    expect { described_class.new('0.4.0', date: release_date).call }.to output.to_stdout
    expect(notes_file.read).to eq(
      "# Release Notes\n\n## Unreleased\n\n_No entries yet._\n\n## 0.4.0 (2026-12-01)\n\n- Adjacent bullet.\n"
    )
  end

  it 'warns when finalizing an empty unreleased section (e.g. after a prerelease bump)' do
    notes_file.write(<<~MD)
      # Release Notes

      ## 0.4.0 (unreleased)

      ## 0.4.0.pre.1 (2026-11-30)

      - Added agent-council-ps.
    MD

    expect { described_class.new('0.4.0', date: release_date).call }
      .to output(/Updated lib\/agent_council\/version\.rb/).to_stdout
      .and output(/WARNING: RELEASE_NOTES\.md section for 0\.4\.0 is empty/).to_stderr
  end

  it 'aborts when the version is missing or invalid' do
    notes_file.write("# Release Notes\n\n## 0.4.0 (unreleased)\n")

    expect { described_class.new('').call }
      .to output(/Provide a version/).to_stderr
      .and raise_error(SystemExit)

    expect { described_class.new('0.4.0-rc.1').call }
      .to output(/Invalid release version/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts when a versioned unreleased heading does not match the target version' do
    notes_file.write("# Release Notes\n\n## 0.4.0 (unreleased)\n\n- Added agent-council-ps.\n")

    expect { described_class.new('0.5.0', date: release_date).call }
      .to output(/Unreleased heading is for 0\.4\.0, not 0\.5\.0/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'keeps the versioned unreleased heading when bumping to a matching prerelease' do
    notes_file.write("# Release Notes\n\n## 0.4.0 (unreleased)\n\n- Added agent-council-ps.\n")

    expect { described_class.new('0.4.0.pre.1', date: release_date).call }.to output.to_stdout

    expect(version_file.read).to include("VERSION = '0.4.0.pre.1'")
    expect(notes_file.read)
      .to include("## 0.4.0 (unreleased)\n\n_No entries yet._\n\n## 0.4.0.pre.1 (2026-12-01)\n\n- Added")
  end

  it 'supports a v-prefixed versioned unreleased heading' do
    notes_file.write("# Release Notes\n\n## v0.4.0 (unreleased)\n\n- Added agent-council-ps.\n")

    expect { described_class.new('0.4.0', date: release_date).call }.to output.to_stdout
    expect(notes_file.read).to include("## 0.4.0 (2026-12-01)\n\n- Added agent-council-ps.")
  end

  it 'ignores unreleased and dated headings inside fenced code blocks and HTML comments' do
    notes_file.write(<<~MD)
      # Release Notes

      <!--
      ## Unreleased
      -->

      ```markdown
      ## 0.4.0 (unreleased)
      ```

      ## 0.4.0 (unreleased)

      _No entries yet._

      - Documented example:

        ```markdown
        ## 0.4.0 (2026-12-01)
        ```

      ## 0.3.0 (2026-11-20)

      - Earlier release.
    MD

    expect { described_class.new('0.4.0', date: release_date).call }.to output(/Updated/).to_stdout

    expect(notes_file.read).to eq(<<~MD)
      # Release Notes

      <!--
      ## Unreleased
      -->

      ```markdown
      ## 0.4.0 (unreleased)
      ```

      ## 0.4.0 (2026-12-01)

      - Documented example:

        ```markdown
        ## 0.4.0 (2026-12-01)
        ```

      ## 0.3.0 (2026-11-20)

      - Earlier release.
    MD
  end

  it 'does not strip _No entries yet._ from inside fenced code blocks or HTML comments' do
    notes_file.write(<<~MD)
      # Release Notes

      ## 0.4.0 (unreleased)

      _No entries yet._

      - Documented placeholder:

        ```markdown
        _No entries yet._
        ```

      <!--
      _No entries yet._
      -->

      ## 0.3.0 (2026-11-20)
    MD

    expect { described_class.new('0.4.0', date: release_date).call }.to output(/Updated/).to_stdout

    expect(notes_file.read).to eq(<<~MD)
      # Release Notes

      ## 0.4.0 (2026-12-01)

      - Documented placeholder:

        ```markdown
        _No entries yet._
        ```

      <!--
      _No entries yet._
      -->

      ## 0.3.0 (2026-11-20)
    MD
  end

  it 'aborts cleanly on a versioned unreleased heading with a trailing inline comment' do
    notes_file.write("# Release Notes\n\n## 0.4.0 (unreleased) <!-- note -->\n\n- Change.\n")

    expect { described_class.new('0.4.0', date: release_date).call }
      .to output(/Unsupported unreleased heading/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts when the target version is older than current VERSION or latest released heading' do
    notes_file.write("# Release Notes\n\n## Unreleased\n\n- Change.\n\n## 0.3.0 (2026-11-20)\n")

    expect { described_class.new('0.3.9', date: release_date).call }
      .to output(/older than current VERSION 0\.4\.0\.pre/).to_stderr
      .and raise_error(SystemExit)

    version_file.write("module AgentCouncil\n  VERSION = '0.2.0'\nend\n")
    expect { described_class.new('0.2.1', date: release_date).call }
      .to output(/must be newer than latest released version 0\.3\.0/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts when unreleased headings are missing, duplicated, or the version is already released' do
    notes_file.write("# Release Notes\n\n## 0.3.0 (2026-11-20)\n")

    expect { described_class.new('0.4.0', date: release_date).call }
      .to output(/No unreleased heading found/).to_stderr
      .and raise_error(SystemExit)

    notes_file.write("# Release Notes\n\n## Unreleased\n\n## 0.4.0 (unreleased)\n")
    expect { described_class.new('0.4.0', date: release_date).call }
      .to output(/Found 2 unreleased headings/).to_stderr
      .and raise_error(SystemExit)

    notes_file.write("# Release Notes\n\n## Unreleased\n\n## 0.4.0 (2026-12-01)\n")
    expect { described_class.new('0.4.0', date: release_date).call }
      .to output(/already contain a heading for 0\.4\.0/).to_stderr
      .and raise_error(SystemExit)
  end

  describe 'breaking-release reminder' do
    let(:reminder) { 'so it may carry breaking changes' }

    def write_current_version(version)
      version_file.write(version_file.read.sub(/VERSION = '[^']+'/, "VERSION = '#{version}'"))
    end

    # Writes release notes with an "## Unreleased" section above dated headings for `released`.
    def write_notes(*released)
      dated = released.map { |version| "## #{version} (2026-11-01)\n\n- Released.\n" }
      notes_file.write("# Release Notes\n\n## Unreleased\n\n- Changed things.\n\n#{dated.join("\n")}")
    end

    def bump(version)
      -> { described_class.new(version, date: release_date).call }
    end

    it 'is printed, before the next steps, for a new minor version while the major is 0' do
      write_current_version('0.9.1')
      write_notes('0.9.1', '0.9.0')
      expect(&bump('0.10.0')).to output(
        a_string_including("NOTE: 0.10.0 is in a new minor version, 0.10, since 0.9.1, #{reminder}",
          '0.9.1, with migration notes for users')
          .and(satisfy { |out| out.index('NOTE:') < out.index('Next steps:') })
      ).to_stdout
    end

    it 'is printed for a new major version' do
      write_current_version('1.4.0')
      write_notes('1.4.0')
      expect(&bump('2.0.0'))
        .to output(/2\.0\.0 is in a new major version, 2, since 1\.4\.0, #{reminder}/).to_stdout
    end

    it 'is printed when leaving 0.x' do
      write_current_version('0.10.0')
      write_notes('0.10.0')
      expect(&bump('1.0.0')).to output(/1\.0\.0 is in a new major version, 1, since 0\.10\.0/).to_stdout
    end

    it 'is printed for the first prerelease of a new minor version in 0.x' do
      write_notes('0.3.0')
      expect(&bump('0.4.0.pre.1'))
        .to output(/0\.4\.0\.pre\.1 is in a new minor version, 0\.4, since 0\.3\.0/).to_stdout
    end

    it 'is printed when finalizing a stable release after its prereleases, against the last stable one' do
      write_current_version('0.4.0.pre.2')
      write_notes('0.4.0.pre.2', '0.4.0.pre.1', '0.3.0')
      expect(&bump('0.4.0')).to output(/0\.4\.0 is in a new minor version, 0\.4, since 0\.3\.0/).to_stdout
    end

    it 'is omitted for a patch release in 0.x' do
      write_current_version('0.4.0')
      write_notes('0.4.0')
      expect(&bump('0.4.1')).to output(
        a_string_including('git --no-pager diff', "Release version 0.4.1'", 'bin/pre-release-check')
          .and(satisfy { |out| !out.include?(reminder) })
      ).to_stdout
    end

    it 'is printed for a patch release in a new minor version whose .0 is not in the notes' do
      write_current_version('0.9.0')
      write_notes('0.9.0')
      expect(&bump('0.10.1')).to output(/0\.10\.1 is in a new minor version, 0\.10, since 0\.9\.0/).to_stdout
    end

    it 'is omitted for a new minor version after 1.0' do
      write_current_version('1.4.0')
      write_notes('1.4.0')
      expect(&bump('1.5.0')).not_to output(/#{reminder}/).to_stdout
    end

    it 'is omitted when bumping between prereleases of the same version' do
      write_current_version('0.4.0.pre.1')
      write_notes('0.4.0.pre.1', '0.3.0')
      expect(&bump('0.4.0.pre.2')).not_to output(/#{reminder}/).to_stdout
    end

    it 'is omitted for the first release, with nothing to compare against' do
      write_notes
      expect(&bump('0.4.0')).not_to output(/#{reminder}/).to_stdout
    end

    it 'is omitted for a first stable release after prereleases, with no stable one to compare against' do
      write_current_version('1.0.0.pre.1')
      write_notes('1.0.0.pre.1')
      expect(&bump('1.0.0')).not_to output(/#{reminder}/).to_stdout
    end
  end
end
