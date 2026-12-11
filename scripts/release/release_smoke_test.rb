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

      # gem_file defaults to pkg/release/agent-council-<VERSION>.gem (built by
      # bin/pre-release-check, separate from pkg/ where rake build writes).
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
          stage_dependencies(spec)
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
        relative_path = ReleaseMetadata.release_gem_path(version)
        release_gem = ROOT.join(relative_path)
        return release_gem if release_gem.file?

        Release.abort_with("#{relative_path} not found; run bin/pre-release-check first, " \
                           "or pass a gem path: rake 'release:smoke_test[path.gem]'")
      end

      private def gem_spec(gem_file)
        Gem::Package.new(gem_file.to_s).spec
      rescue Gem::Package::FormatError, Gem::Security::Exception, ArgumentError, Zlib::Error => e
        Release.abort_with("#{gem_file} is not a valid gem: #{e.message}")
      end

      # Copies the installed gems that the gem's declared runtime dependencies resolve to
      # (recursively) into the temporary gem directory: their files, compiled extensions and
      # specification, so `gem install --ignore-dependencies` leaves them loadable. Copying
      # avoids reinstalling, which would recompile native extensions. Default gems are left
      # out; they load from Ruby's own library directory.
      #
      # Each is copied into the layout of a gem installed there, whatever its own layout, since
      # a dependency from a Bundler path or git source lives in a checkout, with a gemspec that
      # is not named for its version. From a checkout, only the files its spec lists are
      # copied, leaving out .git and other files the gem would not package.
      private def stage_dependencies(spec)
        dependency_closure(spec).reject(&:default_gem?).each do |dep|
          stage_gem_files(dep, File.join(@gem_home, 'gems', dep.full_name))
          stage_directory(dep.extension_dir, File.join(@gem_home, 'extensions', Gem::Platform.local.to_s,
            Gem.extension_api_version, dep.full_name))
          specifications = File.join(@gem_home, 'specifications')
          FileUtils.mkdir_p(specifications)
          File.write(File.join(specifications, "#{dep.full_name}.gemspec"), dep.to_ruby)
        end
      end

      # An installed gem's directory holds only what the gem packaged, so it is copied whole (its
      # cached specification may list only some files). A checkout is anywhere else.
      private def stage_gem_files(dep, target)
        installed_dir = File.join(dep.base_dir, 'gems', dep.full_name)
        return stage_directory(dep.full_gem_path, target) if
          File.expand_path(dep.full_gem_path) == File.expand_path(installed_dir)

        checkout_files(dep).each do |file|
          FileUtils.mkdir_p(File.dirname(File.join(target, file)))
          FileUtils.cp(File.join(dep.full_gem_path, file), File.join(target, file))
        end
      end

      # The files a checkout's spec lists, which must exist; otherwise the staged gem would lack
      # its code and fail later with an unexplained LoadError. Symlinks are followed, since
      # staging needs only loadable content: one to a file is copied as a file, and a dangling
      # one counts as missing. A directory entry (as from a Dir['lib/**/*'] glob), or a symlink
      # to one, is skipped; files under it that the spec lists are copied themselves.
      private def checkout_files(dep)
        missing = dep.files.reject { |file| File.exist?(File.join(dep.full_gem_path, file)) }
        unless missing.empty?
          Release.abort_with("Runtime dependency #{dep.full_name} lists file(s) missing from " \
                             "#{dep.full_gem_path}: #{missing.join(', ')}")
        end

        if dep.files.empty?
          Release.abort_with("Runtime dependency #{dep.full_name} in #{dep.full_gem_path} lists no files " \
                             'to stage (is it a Bundler path source without a gemspec?)')
        end
        files = dep.files.reject { |file| File.directory?(File.join(dep.full_gem_path, file)) }
        return files unless files.empty?

        Release.abort_with("Runtime dependency #{dep.full_name} in #{dep.full_gem_path} lists only " \
                           'directories, no files to stage')
      end

      private def stage_directory(source, target)
        return unless File.directory?(source)

        FileUtils.mkdir_p(File.dirname(target))
        FileUtils.cp_r(source, target)
      end

      # Includes default gems, and what they depend on, since one could depend on a gem that is
      # not a default gem.
      private def dependency_closure(spec, visited = {})
        spec.runtime_dependencies.each do |dependency|
          dep = dependency.to_spec
          next if visited.key?(dep.full_name)

          visited[dep.full_name] = dep
          dependency_closure(dep, visited)
        end
        visited.values
      rescue Gem::MissingSpecError => e
        # Also raised (as MissingSpecVersionError) when only other versions are installed.
        Release.abort_with('A runtime dependency is not installed at a version the gem accepts ' \
                           "(run bundle install): #{e.message}")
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
