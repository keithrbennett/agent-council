# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../../scripts/release/release_smoke_test'

RSpec.describe AgentCouncil::Release::ReleaseSmokeTest do
  let(:project_root) { File.expand_path('../..', __dir__) }
  let(:tmp_dir) { Dir.mktmpdir('agent-council-smoke-spec') }
  let(:gem_file) { File.join(tmp_dir, 'agent-council.gem') }

  after { FileUtils.remove_entry(tmp_dir) }

  it 'installs a built gem into an isolated GEM_HOME and passes every smoke check', :packaging do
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

  it 'runs every smoke check, then aborts if any failed' do
    File.write(gem_file, 'stands in for a gem; only its SHA256 is read')
    smoke = described_class.new(gem_file)
    allow(smoke).to receive_messages(
      gem_spec:             Gem::Specification.new('agent-council', '1.0.0'),
      stage_dependencies:   nil,
      install:              nil,
      check_version:        'wrong version',
      check_help:           nil,
      check_gem_dir:        nil,
      check_project_url:    'wrong url',
      check_ps_help:        nil,
      check_pi_models_help: nil
    )

    expect { smoke.call }
      .to output(end_with(<<~TEXT)).to_stdout
        ✗ agent-council --version prints the version: wrong version
        ✓ agent-council --help prints usage and paths
        ✓ agent-council --gem-dir has packaged assets
        ✗ agent-council --project-url prints repo URL: wrong url
        ✓ agent-council-ps --help prints usage
        ✓ pi-models --help prints usage
      TEXT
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

  describe 'dependency staging' do
    let(:installed) { Pathname.new(File.join(tmp_dir, 'installed')) }
    let(:gem_home) { File.join(tmp_dir, 'gem_home') }
    let(:smoke) { described_class.new.tap { |test| test.instance_variable_set(:@gem_home, gem_home) } }
    # Where RubyGems looks for a gem's compiled extensions in the temporary gem directory.
    let(:staged_ext_dir) { File.join('extensions', Gem::Platform.local.to_s, Gem.extension_api_version, 'dep-1.0') }
    let(:dep_spec) do
      gem_dir = installed.join('gems/dep-1.0')
      ext_dir = installed.join('extensions/some-platform/some-api/dep-1.0')
      [gem_dir, ext_dir].each { |dir| FileUtils.mkdir_p(dir) }
      gem_dir.join('dep.rb').write('')
      ext_dir.join('dep.so').write('')
      instance_double(Gem::Specification, full_name: 'dep-1.0', default_gem?: false, runtime_dependencies: [],
        base_dir: installed.to_s, full_gem_path: gem_dir.to_s, extension_dir: ext_dir.to_s,
        to_ruby: '# dep-1.0 spec')
    end
    let(:gem_spec) do
      dependency = instance_double(Gem::Dependency, to_spec: dep_spec)
      instance_double(Gem::Specification, runtime_dependencies: [dependency])
    end

    # Dot-files included, so that a staged .git would show.
    def staged
      Dir.glob('**/*', File::FNM_DOTMATCH, base: gem_home).reject { |path| File.basename(path) == '.' }
    end

    before { FileUtils.mkdir_p(gem_home) }

    it "copies each dependency's files, extensions, and specification" do
      smoke.send(:stage_dependencies, gem_spec)
      expect(staged).to include('gems/dep-1.0/dep.rb', "#{staged_ext_dir}/dep.so",
        'specifications/dep-1.0.gemspec')
      expect(File.read(File.join(gem_home, 'specifications/dep-1.0.gemspec'))).to eq('# dep-1.0 spec')
    end

    it 'copies a dependency without compiled extensions' do
      FileUtils.rm_rf(dep_spec.extension_dir)
      smoke.send(:stage_dependencies, gem_spec)
      expect(staged).to include('gems/dep-1.0/dep.rb')
      expect(staged.grep(/extensions/)).to be_empty
    end

    it "stages dependencies' own dependencies, once each" do
      nested = instance_double(Gem::Specification, full_name: 'nested-2.0', default_gem?: false,
        runtime_dependencies: [instance_double(Gem::Dependency, to_spec: dep_spec)])
      top = instance_double(Gem::Specification, runtime_dependencies: [
        instance_double(Gem::Dependency, to_spec: dep_spec), instance_double(Gem::Dependency, to_spec: nested)
      ])
      expect(smoke.send(:dependency_closure, top)).to eq([dep_spec, nested])
    end

    it "stages a default gem's dependencies but not the default gem itself" do
      default = instance_double(Gem::Specification, full_name: 'default-1.0', default_gem?: true,
        runtime_dependencies: [instance_double(Gem::Dependency, to_spec: dep_spec)])
      top = instance_double(Gem::Specification,
        runtime_dependencies: [instance_double(Gem::Dependency, to_spec: default)])
      smoke.send(:stage_dependencies, top)
      expect(staged).to include('specifications/dep-1.0.gemspec')
      expect(staged.grep(/default-1\.0/)).to be_empty
    end

    it 'leaves out default gems, which Ruby provides' do
      allow(dep_spec).to receive(:default_gem?).and_return(true)
      smoke.send(:stage_dependencies, gem_spec)
      expect(staged).to be_empty
    end

    it 'stages real installed gems so that they load from the temporary gem directory alone' do
      real = instance_double(Gem::Specification, runtime_dependencies: [Gem::Dependency.new('rspec-core')])
      smoke.send(:stage_dependencies, real)
      expect(staged).to include(a_string_starting_with('specifications/rspec-support-'))

      script = "gem 'rspec-core'; require 'rspec/core'; require 'rspec/support'; print RSpec::Core::Version::STRING"
      out, err, status = Bundler.with_unbundled_env do
        Open3.capture3({ 'GEM_HOME' => gem_home, 'GEM_PATH' => gem_home }, RbConfig.ruby, '-e', script)
      end
      expect(status).to be_success, err
      expect(out).to eq(Gem.loaded_specs.fetch('rspec-core').version.to_s)
    end

    it 'stages a dependency from a Bundler path or git source, in a checkout, so that it loads' do
      checkout = Pathname.new(File.join(tmp_dir, 'checkouts/depdemo'))
      FileUtils.mkdir_p(checkout.join('lib'))
      checkout.join('lib/depdemo.rb').write("DEPDEMO = 'loaded'\n")
      # Not packaged: version control data and a file the gemspec does not list.
      FileUtils.mkdir_p(checkout.join('.git'))
      checkout.join('.git/HEAD').write("ref: refs/heads/main\n")
      checkout.join('lib/extra.rb').write('')
      path_spec = Gem::Specification.new do |spec|
        spec.name = 'depdemo'
        spec.version = '0.1.0'
        spec.summary = 'A path-sourced dependency'
        spec.authors = ['Test']
        spec.files = ['lib/depdemo.rb']
      end
      path_spec.loaded_from = checkout.join('depdemo.gemspec').to_s
      # As Bundler reports for a path or git source: the checkout itself.
      allow(path_spec).to receive(:full_gem_path).and_return(checkout.to_s)
      top = instance_double(Gem::Specification,
        runtime_dependencies: [instance_double(Gem::Dependency, to_spec: path_spec)])

      smoke.send(:stage_dependencies, top)
      expect(staged).to include('gems/depdemo-0.1.0/lib/depdemo.rb', 'specifications/depdemo-0.1.0.gemspec')
      expect(staged.grep(/\.git|extra\.rb/)).to be_empty

      out, err, status = Bundler.with_unbundled_env do
        Open3.capture3({ 'GEM_HOME' => gem_home, 'GEM_PATH' => gem_home }, RbConfig.ruby, '-e',
          "gem 'depdemo', '0.1.0'; require 'depdemo'; print DEPDEMO")
      end
      expect(status).to be_success, err
      expect(out).to eq('loaded')
    end

    # Stages a dependency from a checkout whose spec lists `files`; the block sets up the checkout.
    def stage_checkout(name, files, &setup)
      checkout = File.join(tmp_dir, 'checkouts', name)
      FileUtils.mkdir_p(checkout)
      Dir.chdir(checkout, &setup) if setup
      path_spec = instance_double(Gem::Specification, full_name: "#{name}-0.1.0", default_gem?: false,
        runtime_dependencies: [], base_dir: tmp_dir, full_gem_path: checkout, extension_dir: '/nonexistent',
        files: files, to_ruby: '')
      top = instance_double(Gem::Specification,
        runtime_dependencies: [instance_double(Gem::Dependency, to_spec: path_spec)])
      smoke.send(:stage_dependencies, top)
    end

    def write(path, content = '')
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, content)
    end

    it "skips directory entries in a checkout dependency's files, copying only the files listed" do
      stage_checkout('globbed', ['lib/sub', 'lib/sub/thing.rb']) do
        write('lib/sub/thing.rb')
        write('lib/sub/unlisted.rb')
      end
      expect(staged).to include('gems/globbed-0.1.0/lib/sub/thing.rb')
      expect(staged.grep(/unlisted/)).to be_empty
    end

    it 'skips a symlink to a directory like a directory' do
      stage_checkout('dirlink', ['lib/dirlink/thing.rb', 'lib/dirlink']) do
        write('real/thing.rb')
        FileUtils.mkdir_p('lib')
        File.symlink('../real', 'lib/dirlink')
      end
      expect(staged).to include('gems/dirlink-0.1.0/lib/dirlink/thing.rb')
      expect(File.symlink?(File.join(gem_home, 'gems/dirlink-0.1.0/lib/dirlink'))).to be(false)
    end

    it 'copies a symlink to a file as a file' do
      stage_checkout('filelink', ['lib/filelink.rb']) do
        write('real.rb', "FILELINK = 1\n")
        FileUtils.mkdir_p('lib')
        File.symlink('../real.rb', 'lib/filelink.rb')
      end
      staged_file = File.join(gem_home, 'gems/filelink-0.1.0/lib/filelink.rb')
      expect(File.symlink?(staged_file)).to be(false)
      expect(File.read(staged_file)).to eq("FILELINK = 1\n")
    end

    it 'aborts when a dependency in a checkout lists no files' do
      expect { stage_checkout('nofiles', []) }
        .to output(/Runtime dependency nofiles-0\.1\.0 in .* lists no files to stage/).to_stderr
        .and raise_error(SystemExit)
    end

    it 'aborts when a dependency in a checkout lists only directories' do
      expect { stage_checkout('onlydirs', ['lib/sub']) { write('lib/sub/thing.rb') } }
        .to output(/Runtime dependency onlydirs-0\.1\.0 in .* lists only directories, no files to stage/)
        .to_stderr
        .and raise_error(SystemExit)
    end

    it 'aborts when a dependency in a checkout lists files that are missing, or dangling symlinks' do
      files = ['lib/gone.rb', 'lib/deleted.rb', 'lib/dangling.rb']
      expect do
        stage_checkout('gone', files) do
          write('lib/gone.rb')
          File.symlink('nowhere.rb', 'lib/dangling.rb')
        end
      end.to output(%r{gone-0\.1\.0 lists file\(s\) missing from .*: lib/deleted\.rb, lib/dangling\.rb\n})
        .to_stderr
        .and raise_error(SystemExit)
    end

    it 'aborts when a declared dependency is not installed' do
      allow(gem_spec.runtime_dependencies.first).to receive(:to_spec)
        .and_raise(Gem::MissingSpecError.new('dep', '>= 0'))
      expect { smoke.send(:stage_dependencies, gem_spec) }
        .to output(/A runtime dependency is not installed at a version the gem accepts/).to_stderr
        .and raise_error(SystemExit)
    end
  end
end
