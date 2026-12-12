# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

RSpec.describe 'images' do
  let(:project_root) { File.expand_path('..', __dir__) }

  it 'has the SVGs that scripts/images/make_images.rb generates' do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p([File.join(dir, 'scripts'), File.join(dir, 'images')])
      FileUtils.cp_r(File.join(project_root, 'scripts/images'), File.join(dir, 'scripts'))
      output, status = Open3.capture2e(RbConfig.ruby, File.join(dir, 'scripts/images/make_images.rb'))
      expect(status).to be_success, output

      generated = Dir.children(File.join(dir, 'images'))
      expect(generated).to contain_exactly('logo.svg', 'banner.svg', 'social-preview.svg')
      stale = generated.reject do |name|
        committed = File.join(project_root, 'images', name)
        File.exist?(committed) && File.binread(committed) == File.binread(File.join(dir, 'images', name))
      end
      expect(stale).to be_empty, "Run `rake images` to update: #{stale.join(', ')}"
    end
  end

  # documentation_links_spec.rb checks only relative Markdown links, and the
  # banner's is an absolute URL in an <img>, since the gem doesn't include it.
  it "has the image that the README's banner links to" do
    readme = File.read(File.join(project_root, 'README.md'), encoding: 'UTF-8')
    path = readme[%r{src="https://raw\.githubusercontent\.com/[^/]+/agent-council/main/([^"]+)"}, 1]
    expect(path).not_to be_nil, "README.md has no image from this repository's main branch"
    expect(File).to exist(File.join(project_root, path))
  end
end
