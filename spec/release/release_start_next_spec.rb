# frozen_string_literal: true

require 'date'
require 'spec_helper'
require 'stringio'
require 'tmpdir'
require_relative '../../scripts/release/release_bump'
require_relative '../../scripts/release/release_start_next'

RSpec.describe AgentCouncil::Release::ReleaseStartNext do
  let(:root) { Pathname.new(Dir.mktmpdir) }
  let(:version_file) { root.join('lib/agent_council/version.rb') }
  let(:notes_file) { root.join('RELEASE_NOTES.md') }
  let(:files) { [version_file, notes_file] }

  before do
    version_file.dirname.mkpath
    version_file.write("module AgentCouncil\n  VERSION = '0.13.0'\nend\n")
    notes_file.write("# Release Notes\n\n## 0.13.0 (2026-12-16)\n\n* Café\n")
  end

  after { root.rmtree }

  def capture_output(swallow_exit: false)
    orig_out = $stdout
    orig_err = $stderr
    out = StringIO.new
    err = StringIO.new
    $stdout = out
    $stderr = err
    result = begin
      yield
    rescue SystemExit => e
      raise unless swallow_exit

      e
    end
    [result, out.string, err.string]
  ensure
    $stdout = orig_out
    $stderr = orig_err
  end

  def start_next
    capture_output(swallow_exit: true) { described_class.new(root: root).call }
  end

  def rejected_start_next
    before = files.map(&:binread)
    result, _out, err = start_next
    expect(result).to be_a(SystemExit)
    expect(files.map(&:binread)).to eq(before)
    err
  end

  it 'bumps VERSION to the next patch prerelease and inserts an unreleased heading with placeholder' do
    _result, out, err = start_next

    expect(version_file.read).to eq("module AgentCouncil\n  VERSION = '0.13.1.pre'\nend\n")
    expect(notes_file.read(encoding: 'UTF-8')).to eq(
      "# Release Notes\n\n## 0.13.1 (unreleased)\n\n_No entries yet._\n\n" \
      "## 0.13.0 (2026-12-16)\n\n* Café\n"
    )
    expect(out).to include('0.13.1.pre', "git commit -m 'Start development on 0.13.1.pre'")
    expect(err).to be_empty
  end

  it 'reuses a placeholder-only generic "## Unreleased" heading above the current release' do
    notes_file.write(
      "# Release Notes\n\n## Unreleased\n\n_No entries yet._\n\n## 0.13.0 (2026-12-16)\n\n* Café\n"
    )
    _result, _out, err = start_next

    expect(err).to be_empty
    expect(version_file.read).to eq("module AgentCouncil\n  VERSION = '0.13.1.pre'\nend\n")
    expect(notes_file.read(encoding: 'UTF-8')).to eq(
      "# Release Notes\n\n## 0.13.1 (unreleased)\n\n_No entries yet._\n\n" \
      "## 0.13.0 (2026-12-16)\n\n* Café\n"
    )
  end

  it 'reuses an empty generic "## Unreleased" heading and adds the placeholder' do
    notes_file.write("# Release Notes\n\n## Unreleased\n\n## 0.13.0 (2026-12-16)\n\n* Café\n")
    _result, _out, err = start_next

    expect(err).to be_empty
    expect(notes_file.read(encoding: 'UTF-8')).to eq(
      "# Release Notes\n\n## 0.13.1 (unreleased)\n\n_No entries yet._\n\n" \
      "## 0.13.0 (2026-12-16)\n\n* Café\n"
    )
  end

  it 'works seamlessly right after ReleaseBump finalizes a generic "## Unreleased" heading' do
    version_file.write("module AgentCouncil\n  VERSION = '0.13.0.pre'\nend\n")
    notes_file.write(
      "# Release Notes\n\n## Unreleased\n\n- New feature.\n\n## 0.12.0 (2026-12-10)\n\n- Old.\n"
    )
    stub_const('AgentCouncil::Release::ReleaseBump::ROOT', root)

    expect { AgentCouncil::Release::ReleaseBump.new('0.13.0', date: Date.new(2026, 12, 16)).call }
      .to output(/Updated/).to_stdout

    result, _out, err = start_next
    expect(result).not_to be_a(SystemExit)
    expect(err).to be_empty
    expect(version_file.read).to eq("module AgentCouncil\n  VERSION = '0.13.1.pre'\nend\n")
    expect(notes_file.read(encoding: 'UTF-8')).to eq(
      "# Release Notes\n\n## 0.13.1 (unreleased)\n\n_No entries yet._\n\n" \
      "## 0.13.0 (2026-12-16)\n\n- New feature.\n\n## 0.12.0 (2026-12-10)\n\n- Old.\n"
    )
  end

  it 'preserves CRLF line endings' do
    files.each { |file| file.binwrite(file.binread.gsub("\n", "\r\n")) }
    start_next
    expect(notes_file.binread).to include(
      "## 0.13.1 (unreleased)\r\n\r\n_No entries yet._\r\n\r\n## 0.13.0 (2026-12-16)\r\n"
    )
    expect(files.map(&:binread)).to all(satisfy { |text| text.count("\n") == text.scan("\r\n").size })
  end

  it 'derives the inserted newline style from the target heading line on mixed-ending files' do
    notes_file.binwrite("# Release Notes\n\n## 0.13.0 (2026-12-16)\n\n* Stray CRLF\r\n")
    start_next
    expect(notes_file.binread).to start_with(
      "# Release Notes\n\n## 0.13.1 (unreleased)\n\n_No entries yet._\n\n## 0.13.0 (2026-12-16)\n"
    )
  end

  it 'ignores a release heading inside a comment, including indented comments' do
    comment = "    <!--\n## 0.12.0 (2025-01-01)\n\n## 0.13.0 (2026-12-16)\n-->\n"
    notes_file.write(comment + notes_file.read)
    start_next
    expect(notes_file.read(encoding: 'UTF-8')).to start_with(
      "#{comment}# Release Notes\n\n## 0.13.1 (unreleased)\n\n_No entries yet._\n\n## 0.13.0 (2026-12-16)"
    )
  end

  it 'rejects a prerelease VERSION' do
    version_file.write("VERSION = '0.13.1.pre'\n")
    expect(rejected_start_next).to include('already a prerelease')
  end

  it 'rejects an unreadable VERSION' do
    version_file.write("VERSION = '0.13'\n")
    expect(rejected_start_next).to include('does not have exactly one valid VERSION')
  end

  it 'rejects when the current version has no finalized heading in RELEASE_NOTES.md' do
    notes_file.write("# Release Notes\n\n## 0.13.0 (unreleased)\n\n* New\n")
    expect(rejected_start_next).to include('has no finalized heading for 0.13.0')
  end

  it 'rejects when RELEASE_NOTES.md has a versioned, populated, annotated, or trailing unreleased heading' do
    notes_file.write("# Release Notes\n\n## 0.14.0 (unreleased)\n\n## 0.13.0 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('already has an unreleased heading')

    notes_file.write("# Release Notes\n\n## Unreleased\n\n- Pending.\n\n## 0.13.0 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('already has an unreleased heading')

    notes_file.write("# Release Notes\n\n## Unreleased (Breaking)\n\n## 0.13.0 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('already has an unreleased heading')

    notes_file.write("# Release Notes\n\n## 0.13.0 (2026-12-16)\n\n* Café\n\n## Unreleased\n")
    expect(rejected_start_next).to include('already has an unreleased heading')

    notes_file.write(
      "# Release Notes\n\n## Unreleased\n\n## Notes\n\n- Pending.\n\n## 0.13.0 (2026-12-16)\n\n* Café\n"
    )
    expect(rejected_start_next).to include('already has an unreleased heading')
  end

  it 'rejects when VERSION is not the latest release in RELEASE_NOTES.md' do
    notes_file.write("# Release Notes\n\n## 0.14.0 (2026-12-17)\n\n* Newer\n\n" \
                     "## 0.13.0 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('is not the latest release in RELEASE_NOTES.md (0.14.0)')
  end

  it 'rejects a version without exactly three segments' do
    version_file.write("VERSION = '0.13.0.1'\n")
    notes_file.write("# Release Notes\n\n## 0.13.0.1 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('must have exactly three segments')
  end

  it 'inserts above the current version heading even if an older heading appears earlier' do
    notes_file.write("# Release Notes\n\n## 0.12.0\n\n* Older\n\n## 0.13.0 (2026-12-16)\n\n* Café\n")
    start_next
    expect(notes_file.read(encoding: 'UTF-8')).to eq(
      "# Release Notes\n\n## 0.12.0\n\n* Older\n\n" \
      "## 0.13.1 (unreleased)\n\n_No entries yet._\n\n## 0.13.0 (2026-12-16)\n\n* Café\n"
    )
  end

  %w[lib/agent_council/version.rb RELEASE_NOTES.md].each do |path|
    it "restores both files and can be run again after a partial write failure on #{path}" do
      failing = described_class.new(root: root)
      failed_once = false
      allow(failing).to receive(:write).and_call_original
      allow(failing).to receive(:write).with(path, anything) do |target, content|
        unless failed_once
          failed_once = true
          root.join(target).binwrite(content[0, 5])
          raise Errno::ENOSPC
        end
        root.join(target).binwrite(content)
      end
      expect { failing.call }.to raise_error(Errno::ENOSPC)

      result, _out, _err = start_next
      expect(result).not_to be_a(SystemExit)
      expect(version_file.read).to include('0.13.1.pre')
      expect(notes_file.read).to include('## 0.13.1 (unreleased)')
    end
  end

  it 'does not rewrite RELEASE_NOTES.md or warn if writing VERSION fails without modifying it' do
    failing = described_class.new(root: root)
    allow(failing).to receive(:write).and_call_original
    allow(failing).to receive(:write).with('lib/agent_council/version.rb', anything).and_raise(Errno::EACCES)
    expect(failing).not_to receive(:write).with('RELEASE_NOTES.md', anything)
    expect { failing.call }
      .to raise_error(Errno::EACCES)
      .and output('').to_stderr
  end

  it 'warns and re-raises the original error if rollback also fails after a file was modified' do
    failing = described_class.new(root: root)
    allow(failing).to receive(:write).and_call_original
    allow(failing).to receive(:write).with('RELEASE_NOTES.md', anything).and_raise(Errno::ENOSPC)
    allow(failing).to receive(:write).with('lib/agent_council/version.rb', /0\.13\.0/).and_raise(Errno::EACCES)
    expect { failing.call }
      .to raise_error(Errno::ENOSPC)
      .and output(%r{WARNING: Failed to restore lib/agent_council/version\.rb}).to_stderr
  end
end
