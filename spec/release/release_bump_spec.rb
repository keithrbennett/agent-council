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
end
