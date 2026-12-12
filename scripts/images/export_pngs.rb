#!/usr/bin/env ruby
# frozen_string_literal: true

# Exports the PNGs in images/ from their SVGs, with Chrome or Chromium: those
# named as arguments (such as icon), or all of them.

require 'open3'
require 'tmpdir'

IMAGES_DIR = File.expand_path('../../images', __dir__)
# Each PNG's name, without the extension, and its width and height.
PNGS = { 'icon' => [512, 512], 'social-preview' => [1280, 640] }.freeze
BROWSERS = [
  'google-chrome', 'google-chrome-stable', 'chromium', 'chromium-browser',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/Applications/Chromium.app/Contents/MacOS/Chromium'
].freeze

def find_browser
  dirs = ENV.fetch('PATH', '').split(File::PATH_SEPARATOR)
  BROWSERS.find do |name|
    paths = name.start_with?('/') ? [name] : dirs.map { |dir| File.join(dir, name) }
    paths.any? { |path| File.file?(path) && File.executable?(path) }
  end
end

# A PNG's width and height, from its header; nil if it isn't a PNG.
def png_size(path)
  header = File.binread(path, 24)
  header.unpack('@16NN') if header&.start_with?("\x89PNG".b) && header.size == 24
rescue Errno::ENOENT
  nil
end

def export(browser, name, width, height)
  svg = [File.binread(File.join(IMAGES_DIR, "#{name}.svg"))].pack('m0')
  # The page is passed as a URL, not a file, since a Chromium installed as a
  # snap can't read the system's temporary directory. Its title, in the
  # dumped DOM, tells whether the SVG loaded: if not, as when it's malformed,
  # the browser still takes a screenshot, of a broken image.
  page = '<body style="margin:0"><img style="display:block;width:100vw;height:100vh" ' \
    "onload=\"document.title='loaded'\" src=\"data:image/svg+xml;base64,#{svg}\">"
  # Replaces the PNG only if the SVG loads and the new one is the right size.
  new_png = File.join(IMAGES_DIR, "#{name}.new.png")
  dom, errors, = Dir.mktmpdir do |profile|
    Open3.capture3(browser, '--headless=new', '--disable-gpu', '--hide-scrollbars',
      "--user-data-dir=#{profile}", '--default-background-color=00000000',
      "--window-size=#{width},#{height}", "--screenshot=#{new_png}", '--dump-dom',
      "data:text/html;base64,#{[page].pack('m0')}")
  end
  abort "#{browser} didn't export #{name}.png:\n#{errors}" unless png_size(new_png) == [width, height]

  unless dom.include?('<title>loaded</title>')
    abort "images/#{name}.png wasn't updated: #{name}.svg didn't load. Is it valid?\n#{errors}"
  end

  File.rename(new_png, File.join(IMAGES_DIR, "#{name}.png"))
  puts "Exported images/#{name}.png"
ensure
  File.delete(new_png) if new_png && File.exist?(new_png)
end

names = ARGV.empty? ? PNGS.keys : ARGV
unknown = names - PNGS.keys
abort "Unknown image: #{unknown.join(', ')} (expected #{PNGS.keys.join(' or ')})" unless unknown.empty?

browser = find_browser
abort "The PNGs in images/ weren't updated: exporting them needs Chrome or Chromium." unless browser

names.each { |name| export(browser, name, *PNGS[name]) }
