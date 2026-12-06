# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'
require_relative '../../scripts/release/release_smoke_test'

RSpec.describe AgentCouncil::Release::ReleaseSmokeTest do
  let(:project_root) { File.expand_path('../..', __dir__) }
  let(:tmp_dir) { Dir.mktmpdir('agent-council-smoke-spec') }
  let(:gem_file) { File.join(tmp_dir, 'agent-council.gem') }

  after { FileUtils.remove_entry(tmp_dir) }

  it 'installs a built gem into an isolated GEM_HOME and passes every smoke check' do
    _out, err, status = Bundler.with_unbundled_env do
      Open3.capture3('gem', 'build', 'agent-council.gemspec', '--output', gem_file, chdir: project_root)
    end
    expect(status).to be_success, err

    expect { described_class.new(gem_file).call }.to output(
      include(
        "Testing #{gem_file} (SHA256: ",
        '✓ agent-council --version prints the version',
        '✓ agent-council --help prints usage and paths',
        '✓ agent-council --gem-dir has packaged assets',
        '✓ agent-council --project-url prints repo URL',
        '✓ agent-council-ps --help prints usage',
        '✓ pi-models --help prints usage',
        'Smoke test passed for agent-council.gem.'
      )
    ).to_stdout
  end

  it 'aborts when given a missing gem path' do
    missing = File.join(tmp_dir, 'does-not-exist.gem')
    expect { described_class.new(missing).call }
      .to output(/does not exist/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aborts when given an invalid gem file' do
    bad_gem = File.join(tmp_dir, 'corrupt.gem')
    File.write(bad_gem, 'not a gem')
    expect { described_class.new(bad_gem).call }
      .to output(/is not a valid gem/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'aggregates failing smoke checks and aborts' do
    _out, err, status = Bundler.with_unbundled_env do
      Open3.capture3('gem', 'build', 'agent-council.gemspec', '--output', gem_file, chdir: project_root)
    end
    expect(status).to be_success, err

    smoke = described_class.new(gem_file)
    allow(smoke).to receive_messages(check_version: 'wrong version', check_project_url: 'wrong url')

    expect { smoke.call }
      .to output(include('✗ agent-council --version prints the version: wrong version',
        '✗ agent-council --project-url prints repo URL: wrong url')).to_stdout
      .and output(/ERROR: 2 smoke test check\(s\) failed/).to_stderr
      .and raise_error(SystemExit)
  end

  it 'defaults to pkg/release/agent-council-<VERSION>.gem and aborts when missing' do
    fake_root = Pathname.new(File.join(tmp_dir, 'repo'))
    FileUtils.mkdir_p(fake_root.join('lib/agent_council'))
    fake_root.join('lib/agent_council/version.rb').write("module AgentCouncil\n  VERSION = '0.4.0'\nend\n")
    stub_const('AgentCouncil::Release::ReleaseSmokeTest::ROOT', fake_root)

    # A gem in pkg/ (e.g. from `rake build`) is not picked up by default.
    FileUtils.mkdir_p(fake_root.join('pkg'))
    fake_root.join('pkg/agent-council-0.4.0.gem').write('rake-build-bytes')

    smoke = described_class.new
    expect { smoke.send(:resolve_gem_file) }
      .to output(%r{pkg/release/agent-council-0\.4\.0\.gem not found}).to_stderr
      .and raise_error(SystemExit)

    FileUtils.mkdir_p(fake_root.join('pkg/release'))
    release_gem = fake_root.join('pkg/release/agent-council-0.4.0.gem')
    release_gem.write('release-bytes')

    expect(smoke.send(:resolve_gem_file)).to eq(release_gem)
  end
end
