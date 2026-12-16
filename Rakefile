# frozen_string_literal: true

# Only build and install: bundler/gem_tasks would also define `release`, but tagging,
# pushing, and `gem push` stay manual after bin/pre-release-check and release:smoke_test.
require 'bundler/gem_helper'
require 'rspec/core/rake_task'

gem_helper = Bundler::GemHelper.new(__dir__)

desc 'Build the gem into pkg/'
task :build do
  gem_helper.build_gem
end

desc 'Build and install the gem locally'
task :install do
  gem_helper.install_gem
end

require_relative 'scripts/release/pre_release_check'
require_relative 'scripts/release/release_bump'
require_relative 'scripts/release/release_smoke_test'
require_relative 'scripts/release/release_start_next'

namespace :release do
  desc 'Set the gem version and finalize the unreleased heading in RELEASE_NOTES.md'
  task :bump, [:version] do |_task, args|
    AgentCouncil::Release::ReleaseBump.new(args[:version]).call
  end

  desc 'Run pre-release checks (same as bin/pre-release-check); pass rerun_ci to force fresh CI runs'
  task :check, [:rerun_ci] do |_task, args|
    rerun_arg = args[:rerun_ci]
    unless rerun_arg.nil? || rerun_arg.empty? || rerun_arg == 'rerun_ci'
      abort "Unknown argument to release:check: #{rerun_arg.inspect} (expected 'rerun_ci' or no argument)"
    end

    AgentCouncil::Release::PreReleaseCheck.new(rerun_ci: rerun_arg == 'rerun_ci').call
  end

  desc 'Install the built release gem into a temporary gem directory and run its executables'
  task :smoke_test, [:gem_file] do |_task, args|
    AgentCouncil::Release::ReleaseSmokeTest.new(args[:gem_file]).call
  end

  desc 'Bump VERSION to the next patch .pre and add an (unreleased) heading to RELEASE_NOTES.md'
  task :start_next do
    AgentCouncil::Release::ReleaseStartNext.new.call
  end
end

generated_svgs = %w[logo banner social-preview].map { |name| "images/#{name}.svg" }
pngs = %w[icon social-preview].map { |name| "images/#{name}.png" }

# One run writes all the SVGs, so the first that's out of date updates the rest.
# Git doesn't keep files' times, so in a fresh clone everything may look out of
# date, and a different browser version may then change the PNGs slightly.
generated_svgs.each do |svg|
  file svg => %w[scripts/images/make_images.rb scripts/images/lettering.yml] do
    ruby 'scripts/images/make_images.rb'
  end
end

pngs.each do |png|
  file png => [png.ext('svg'), 'scripts/images/export_pngs.rb'] do
    ruby 'scripts/images/export_pngs.rb', File.basename(png, '.png')
  end
end

desc 'Update any out-of-date images in images/ (the PNGs need Chrome or Chromium); -B updates them all'
task images: generated_svgs + pngs

RSpec::Core::RakeTask.new(:spec)

task default: :spec

namespace :security do
  desc 'Audit dependencies for vulnerabilities with bundler-audit'
  task :bundler_audit do
    sh 'bundle exec bundle audit check --update'
  end

  desc 'Audit Ruby and RubyGems for known vulnerabilities with ruby_audit'
  task :ruby_audit do
    sh 'bundle exec ruby-audit check'
  end

  task :all do
    failures = []

    begin
      Rake::Task['security:bundler_audit'].invoke
    rescue => e
      failures << "bundler-audit failed: #{e.message}"
    end

    begin
      Rake::Task['security:ruby_audit'].invoke
    rescue => e
      failures << "ruby-audit failed: #{e.message}"
    end

    if failures.empty?
      puts '--- Security audits completed successfully ---'
      next
    end

    failures.each { |message| warn message }
    abort 'Security audits failed'
  end
end

desc 'Run all security audits'
task security: 'security:all'

# One line per workflow and event (push, pull_request, workflow_dispatch, schedule),
# since the newest run alone would let the Security workflow's quick success, or
# a later scheduled run's, hide a failure.
desc "Show the CI status of HEAD's commit (or, if it has no runs, of the newest run's commit on its " \
  'branch or main), with the logs of any failed jobs'
task :ci do
  require 'json'
  require 'open3'
  $stdout.sync = true # keeps output in order with abort's, on stderr

  gh = ->(*args) do
    out, err, status = Open3.capture3('gh', *args)
    abort "gh #{args.first(2).join(' ')} failed: #{err.strip}" unless status.success?
    out
  rescue Errno::ENOENT
    abort 'rake ci needs the GitHub CLI, gh: https://cli.github.com/'
  end

  git = ->(*args) do
    out, _err, status = Open3.capture3('git', *args)
    status.success? ? out.strip : nil
  end
  # The commit's abbreviated ID, as long as core.abbrev makes it, and
  # subject; or, for a commit this clone doesn't have, as one not fetched
  # yet, its first 7 characters and a note saying so.
  describe = ->(sha) { git.call('log', '-1', '--format=%h %s', sha) || "#{sha[0, 7]} (not in this clone)" }
  runs_for = ->(sha) do
    JSON.parse(gh.call('run', 'list', '--commit', sha, '--limit', '100',
      '--json', 'databaseId,workflowName,event,status,conclusion,url,createdAt'))
  end

  sha, err, status = Open3.capture3('git', 'rev-parse', 'HEAD')
  # git's first line says why; the rest, if any, is usage advice.
  abort "Can't find HEAD's commit: #{err.lines.first.to_s.strip}" unless status.success?
  sha = sha.strip
  puts "CI for #{describe.call(sha)}"
  runs = runs_for.call(sha)
  head_has_runs = !runs.empty?
  unless head_has_runs
    puts "  No runs for this commit. Either it hasn't been pushed, GitHub hasn't\n  " \
      "started its runs yet, or it was never the head commit of a push, pull\n  " \
      'request, or workflow_dispatch on main, which is what the workflows run for.'
    # The current branch, then main, which the workflows run for, since a
    # branch pushed only to backup, say, has no runs. abbrev-ref gives
    # "HEAD" for a detached HEAD.
    branches = [git.call('rev-parse', '--abbrev-ref', 'HEAD'), 'main'].compact.uniq - ['HEAD']
    branch, newest = branches.lazy.filter_map do |name|
      run = JSON.parse(gh.call('run', 'list', '--branch', name, '--limit', '1',
        '--json', 'headSha,createdAt')).first
      [name, run] unless run.nil? || run['headSha'].to_s.empty?
    end.first
    abort "  No runs for #{branches.join(' or ')} either." unless newest

    sha = newest['headSha']
    label = describe.call(sha)
    # Its date, since a quiet branch's newest run may be old.
    puts "\nThe newest run on #{branch}, started #{newest['createdAt']}, is for this commit:",
      "CI for #{label}"
    runs = runs_for.call(sha)
    abort "  gh lists no runs for #{label[/\S+/]}, though." if runs.empty?
  end

  latest = runs.group_by { |run| run.values_at('workflowName', 'event') }
    .map { |_key, group| group.max_by { |run| run['createdAt'] } }
    .sort_by { |run| run.values_at('workflowName', 'event') }
  names = latest.to_h { |run| [run, "#{run['workflowName']} (#{run['event']})"] }
  states = latest.to_h do |run|
    # gh gives a missing conclusion as "", not null.
    conclusion = run['conclusion'].to_s.empty? ? 'unknown' : run['conclusion']
    [run, run['status'] == 'completed' ? conclusion : run['status']]
  end
  name_width = names.values.map(&:length).max
  state_width = states.values.map(&:length).max
  latest.each do |run|
    puts "  #{names[run].ljust(name_width)}  #{states[run].ljust(state_width)}  #{run['url']}"
  end

  # Only these pass; anything else, including a run in progress, doesn't.
  passing = %w[success neutral skipped]
  unfinished = latest.reject { |run| run['status'] == 'completed' }
  failed = latest.select { |run| run['status'] == 'completed' && !passing.include?(run['conclusion']) }
  failed.each do |run|
    log, _err, log_status = Open3.capture3('gh', 'run', 'view', run['databaseId'].to_s, '--log-failed')
    if log_status.success? && !log.strip.empty?
      puts "\n#{names[run]} failed jobs' logs:", log
    else
      puts "\n#{names[run]}: no failed job logs to show (an old gh may show none; see #{run['url']})"
    end
  end

  summary = []
  summary << "Failed: #{failed.map { |run| names[run] }.join(', ')}" unless failed.empty?
  summary << "Not finished: #{unfinished.map { |run| names[run] }.join(', ')}" unless unfinished.empty?
  summary << "HEAD's commit has no runs; these are for #{label[/\S+/]}" unless head_has_runs
  abort "\n#{summary.join("\n")}" unless summary.empty?
end
