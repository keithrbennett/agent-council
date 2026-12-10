# frozen_string_literal: true

# Tracked Markdown stays wrapped at 80 columns, so it reads well as raw text.
# Lines that can't be wrapped are allowed: fenced code, table rows,
# headings, and lines holding a long unbreakable token (a code span, link,
# or URL of 40 or more characters).
require 'spec_helper'
require 'open3'

module MarkdownLineLength
  MAX = 80
  LONG_TOKEN = 40
  ROOT = File.expand_path('..', __dir__)
  TOKEN = /`[^`]+`|\[[^\]]*\]\([^)]*\)|\S+/

  # "file:line (N columns)" for each prose line of path over MAX.
  def self.offenders(path)
    fence = nil
    lines = File.readlines(File.join(ROOT, path), chomp: true, encoding: 'UTF-8')
    lines.each_with_index.filter_map do |line, i|
      stripped = line.strip
      if fence
        fence = nil if stripped.start_with?(fence)
        next
      end
      if stripped.start_with?('```', '~~~')
        fence = stripped[0, 3]
        next
      end
      next unless too_long?(line, stripped)

      "#{path}:#{i + 1} (#{line.length} columns)"
    end
  end

  def self.too_long?(line, stripped)
    line.length > MAX && !stripped.start_with?('|', '#') &&
      line.scan(TOKEN).none? { |token| token.length >= LONG_TOKEN }
  end
end

RSpec.describe 'Markdown line length' do
  it "keeps prose in tracked Markdown within #{MarkdownLineLength::MAX} columns" do
    files, status = Open3.capture2('git', '-C', MarkdownLineLength::ROOT, 'ls-files', '*.md')
    skip 'not a git checkout' unless status.success?

    offenders = files.split("\n").flat_map { |path| MarkdownLineLength.offenders(path) }
    expect(offenders).to be_empty,
      "Rewrap these lines to #{MarkdownLineLength::MAX} columns:\n#{offenders.join("\n")}"
  end
end
