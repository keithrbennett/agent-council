# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'open3'
require 'pathname'
require 'rbconfig'
require 'rubygems/package'
require 'tmpdir'
require_relative 'release_metadata'

module AgentCouncil
  module Release
    # Installs a built gem into a temporary gem directory and runs its installed
    # executables, to catch packaging mistakes (such as missing docs, templates,
    # examples, or entry-point bugs) before `gem push`. Nothing outside the
    # temporary directory is changed.
    class ReleaseSmokeTest
      ROOT = Pathname.new(__dir__).join('../..').expand_path
      PROJECT_URL = 'https://github.com/keithrbennett/agent-council'
      REQUIRED_GEM_FILES = %w[
        README.md
        CAUTIONS.md
        RELEASE_NOTES.md
        RUNAWAY_AGENTS.md
        examples/configs/single.yml
        examples/prompts/smoke-test-prompt.md
        lib/agent_council/templates/analyst_format.md
        lib/agent_council/templates/consolidate_prompt.md
      ].freeze

      # gem_file defaults to the gem bin/pre-release-check builds for the current version, in
      # the repository root, or else the one rake build writes to pkg/.
      def initialize(gem_file = nil)
        @gem_file = gem_file
      end

      def call
        $stdout.sync = true
        gem_file = resolve_gem_file
        spec = gem_spec(gem_file)
        version = spec.version.to_s
        puts "Testing #{gem_file} (SHA256: #{Digest::SHA256.file(gem_file).hexdigest})"

        Dir.mktmpdir('agent-council-smoke') do |gem_home|
          # Resolved, because the installed gem reports paths from __dir__, which resolves
          # symlinks (on macOS the temporary directory is under the symlink /var).
          @gem_home = File.realpath(gem_home)
          @installed_gem = File.join(@gem_home, 'gems', spec.full_name)
          install(gem_file)
          failures = checks(version).filter_map { |name, check| report(name, check.call) }
          if failures.any?
            Release.abort_with("#{failures.size} smoke test check(s) failed for #{gem_file.basename}")
          end
          puts "Smoke test passed for #{gem_file.basename}."
        end
      end

      private def resolve_gem_file
        if @gem_file
          path = Pathname.new(@gem_file).expand_path
          Release.abort_with("#{path} does not exist") unless path.exist?
          Release.abort_with("#{path} is not a gem file") unless path.file?
          return path
        end

        version = ReleaseMetadata.version_from(
          ROOT.join('lib/agent_council/version.rb').read(encoding: 'UTF-8')
        ) or Release.abort_with('Could not read the version from lib/agent_council/version.rb')
        name = "agent-council-#{version}.gem"
        root_gem = ROOT.join(name)
        pkg_gem = ROOT.join('pkg', name)

        if root_gem.file?
          if pkg_gem.file? && pkg_gem.mtime > root_gem.mtime
            warn("NOTE: Using repository-root #{name} (the artifact built by bin/pre-release-check), " \
                 "even though pkg/#{name} is newer. Pass an explicit path to test pkg/#{name}.")
          end
          return root_gem
        end

        if pkg_gem.file?
          warn("NOTE: #{name} not found in repository root; falling back to pkg/#{name}.")
          return pkg_gem
        end

        Release.abort_with("#{name} not found in the repository root or pkg/; run bin/pre-release-check " \
                           "(or rake build) first, or pass a gem path: rake 'release:smoke_test[path.gem]'")
      end

      private def gem_spec(gem_file)
        Gem::Package.new(gem_file.to_s).spec
      rescue Gem::Package::FormatError, Gem::Security::Exception, ArgumentError, Zlib::Error => e
        Release.abort_with("#{gem_file} is not a valid gem: #{e.message}")
      end

      # Each check returns nil on success, or a failure message.
      private def checks(version)
        {
          'agent-council --version prints the version'  => -> { check_version(version) },
          'agent-council --help prints usage and paths' => -> { check_help },
          'agent-council --gem-dir has packaged assets' => -> { check_gem_dir },
          'agent-council --project-url prints repo URL' => -> { check_project_url },
          'agent-council-ps --help prints usage'        => -> { check_ps_help },
          'pi-models --help prints usage'               => -> { check_pi_models_help },
        }
      end

      private def check_version(version)
        out, ok = run_installed('agent-council', '--version')
        expected = "agent-council #{version}"
        "expected #{expected.inspect}, got #{out.inspect}" unless ok && out == expected
      end

      private def check_help
        out, ok = run_installed('agent-council', '--help')
        return "--help failed: #{out}" unless ok
        return 'no usage text' unless out.include?('Usage:') && out.include?('PROMPT_FILE')

        docs_path = out[/^Documentation \(Local\): (.+)$/, 1]
        cautions_path = out[/^Cautions \(Local\):\s+(.+)$/, 1]
        examples_path = out[/^Examples \(Local\):\s+(.+)$/, 1]
        return "Documentation path #{docs_path.inspect} is not in the installed gem" unless
          docs_path&.start_with?("#{@gem_home}/")
        return "Cautions path #{cautions_path.inspect} is not in the installed gem" unless
          cautions_path&.start_with?("#{@gem_home}/")
        return "Examples path #{examples_path.inspect} is not in the installed gem" unless
          examples_path&.start_with?("#{@gem_home}/")
        return "README is missing from the gem: #{docs_path}" unless File.file?(docs_path)
        return "CAUTIONS.md is missing from the gem: #{cautions_path}" unless File.file?(cautions_path)

        nil
      end

      private def check_gem_dir
        out, ok = run_installed('agent-council', '--gem-dir')
        return "--gem-dir failed: #{out}" unless ok
        return "--gem-dir #{out.inspect} is not in the installed gem" unless out.start_with?("#{@gem_home}/")

        missing = REQUIRED_GEM_FILES.reject { |rel| File.file?(File.join(out, rel)) }
        "missing packaged file(s): #{missing.join(', ')}" unless missing.empty?
      end

      private def check_project_url
        out, ok = run_installed('agent-council', '--project-url')
        "expected #{PROJECT_URL.inspect}, got #{out.inspect}" unless ok && out == PROJECT_URL
      end

      private def check_ps_help
        out, ok = run_installed('agent-council-ps', '--help')
        return "agent-council-ps --help failed: #{out}" unless ok

        'no usage text' unless out.include?('Usage: agent-council-ps') && out.include?('RUNAWAY_AGENTS.md')
      end

      private def check_pi_models_help
        out, ok = run_installed('pi-models', '--help')
        return "pi-models --help failed: #{out}" unless ok

        'no usage text' unless out.include?('Usage: pi-models')
      end

      private def report(name, failure)
        puts failure ? "✗ #{name}: #{failure}" : "✓ #{name}"
        failure
      end

      private def install(gem_file)
        gem_command = File.join(RbConfig::CONFIG['bindir'], Gem.win_platform? ? 'gem.cmd' : 'gem')
        out, ok = run_isolated(gem_command, 'install', '--local', '--no-document', '--ignore-dependencies',
          '--install-dir', @gem_home, gem_file.to_s)
        Release.abort_with("Could not install #{gem_file.basename} into #{@gem_home}:\n#{out}") unless ok
        Release.abort_with("#{gem_file.basename} was not installed in #{@installed_gem}") unless
          File.directory?(@installed_gem)
        puts "✓ Installed #{gem_file.basename} into #{@gem_home}"
      end

      # Runs an installed executable from the temporary directory, so this checkout's files
      # are not picked up.
      private def run_installed(executable, *, stdin_data: '')
        run_isolated(RbConfig.ruby, File.join(@gem_home, 'bin', executable), *, stdin_data: stdin_data)
      end

      private def run_isolated(*cmd, stdin_data: '')
        stdout, stderr, status = without_bundler do
          Open3.capture3(isolated_env, *cmd, chdir: @gem_home, stdin_data: stdin_data)
        end
        [status.success? ? stdout.strip : "#{stdout}#{stderr}".strip, status.success?]
      rescue SystemCallError => e
        ["could not run #{cmd.first}: #{e.message}", false]
      end

      private def isolated_env
        {
          'GEM_HOME'           => @gem_home,
          'GEM_PATH'           => @gem_home,
          'AGENT_COUNCIL_OPTS' => nil,
        }
      end

      private def without_bundler(&)
        defined?(Bundler) ? Bundler.with_unbundled_env(&) : yield
      end
    end
  end
end
