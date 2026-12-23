# frozen_string_literal: true

# Tests for lib/agent_council/harnesses.rb, harness lookup by name, and
# for what holds for every harness it lists: the interface, names, argv,
# env, and model_label; plus the scaffolding every harness gives agents (no
# model calls). Harness itself is in harness_spec.rb. Run with: rspec
require 'spec_helper'
require 'tmpdir'
require 'open3'

RSpec.describe AgentCouncil::Harnesses do
  describe '.name_of' do
    it "gives an entry's harness, or pi for one that names none" do
      expect(described_class.name_of({ 'harness' => 'other' })).to eq('other')
      expect(described_class.name_of({ 'provider' => 'p' })).to eq('pi')
      expect(described_class.name_of(nil)).to eq('pi')
    end

    it 'reads a non-string value, as in hand-edited front matter, as the default' do
      expect(described_class.name_of({ 'harness' => false })).to eq('pi')
    end
  end

  describe '.class_for' do
    it "returns the class of the entry's harness" do
      expect(described_class.class_for({ 'harness' => 'pi' })).to be(AgentCouncil::Harnesses::PiHarness)
      expect(described_class.class_for({})).to be(AgentCouncil::Harnesses::PiHarness)
    end

    it 'raises KeyError for an unknown harness' do
      expect { described_class.class_for({ 'harness' => 'nope' }) }.to raise_error(KeyError)
    end
  end

  # The invariants below hold vacuously for an empty registry.
  it 'has at least one harness' do
    expect(described_class::BY_NAME).not_to be_empty
  end

  # What AgentCouncil calls on every harness (see harness.rb): Harness
  # gives defaults for the rest, but these each harness must define.
  it 'gives every harness the methods Harness leaves to it' do
    required = %i[argv usage error_message final_response assistant_messages]
    described_class::BY_NAME.each_value do |harness|
      expect(harness.superclass).to be(described_class::Harness)
      expect(required.map { |name| harness.method(name).owner })
        .to all(satisfy { |owner| owner != described_class::Harness.singleton_class })
    end
  end

  # Helpers are private class methods, so nothing comes to depend on one.
  # Only the class methods the harness and Harness define are counted:
  # singleton_methods would also list those of Object (such as Psych's
  # yaml_tag), and subtracting Object's would miss a helper sharing a name
  # with one.
  it 'makes public only the interface' do
    interface = %i[executable process_name? argv prompt_argv env stdin_data usage error_message exit_detail
      warnings final_response assistant_messages model_label]
    described_class::BY_NAME.each_value do |harness|
      public = [harness, described_class::Harness].flat_map do |klass|
        klass.singleton_class.public_instance_methods(false)
      end
      expect(public.uniq).to match_array(interface)
    end
  end

  # agent-council-ps names an agent's model by its harness's model_label.
  it "reads back each harness's provider and model from its own argv" do
    labels = described_class::BY_NAME.transform_values do |harness|
      harness.model_label(harness.argv('prov', 'org/m'))
    end
    # Claude Code, Codex, Antigravity, Copilot, Cursor, and Muse take no provider; OpenCode's and omp's --model give both.
    expect(labels).to eq('pi' => 'prov / org/m', 'claude' => 'org/m', 'codex' => 'org/m',
      'opencode' => 'prov / org/m', 'agy' => 'org/m', 'omp' => 'prov / org/m', 'copilot' => 'org/m',
      'cursor' => 'org/m', 'muse' => 'org/m')
  end

  # spawn takes String names and values, and commands.json persists
  # agent_env verbatim, so harness overrides must stay within known
  # non-secret keys (never credentials or API tokens).
  it 'gives every harness a non-secret env that spawn accepts' do
    allowed_keys = %w[CLAUDE_CODE_TMPDIR MUSE_NO_AUTO_UPDATE OPENCODE_DB OPENCODE_CONFIG_CONTENT]
    Dir.mktmpdir do |dir|
      described_class::BY_NAME.each_value do |harness|
        env = harness.env(dir)
        expect(env).to be_a(Hash)
        expect(env).to all(satisfy { |name, value|
          name.is_a?(String) && value.is_a?(String)
        })
        expect(env.keys - allowed_keys).to be_empty
      end
    end
  end

  # In a separate process per harness, so nothing else of agent-council
  # is loaded: its argv and default exit_detail must come out as they do
  # here.
  it 'makes each harness work with only its own file required' do
    lib = File.expand_path('../../lib', __dir__)
    described_class::BY_NAME.each_value do |harness|
      feature = Object.const_source_location(harness.name).first.delete_prefix("#{lib}/").delete_suffix('.rb')
      script = "require #{feature.dump}; p [#{harness}.argv('p', 'm'), #{harness}.exit_detail('', '')]"
      out, err, status = Open3.capture3(RbConfig.ruby, '-I', lib, '-e', script)
      expect(status).to be_success, err
      expect(out).to eq("#{[harness.argv('p', 'm'), harness.exit_detail('', '')].inspect}\n")
    end
  end

  it 'names each harness by its own NAME' do
    expect(described_class::BY_NAME).to all(satisfy { |name, harness| name == harness::NAME })
  end

  # The startup check looks for executable on PATH, so it must be what argv runs.
  it 'runs each harness as its executable' do
    runs_as_executable = satisfy { |harness| harness.argv('p', 'm').first == harness.executable }
    expect(described_class::BY_NAME.values).to all(runs_as_executable)
  end

  it 'defaults Harness.executable to NAME, and recognizes each harness by its executable as a process name' do
    expect(described_class::PiHarness.executable).to eq('pi')
    expect(described_class::CursorHarness.executable).to eq('agent')
    described_class::BY_NAME.each_value do |harness|
      expect(harness.process_name?(harness.executable)).to be(true)
    end
  end

  # Harness names go into report filenames unsanitized; validation admits
  # only these names, so each must already be filename-safe.
  it 'has only names that are safe in a filename' do
    expect(described_class::BY_NAME.keys).to all(satisfy { |name| AgentCouncil.sanitize(name) == name })
  end

  describe '.scaffold_text' do
    subject(:scaffold) { described_class.scaffold_text }

    it 'reads a frozen UTF-8 copy of the shipped scaffold.md template' do
      expect(File).to be_file(described_class::SCAFFOLD_PATH)
      expect(scaffold).to eq(File.read(described_class::SCAFFOLD_PATH, encoding: 'UTF-8'))
      expect(scaffold).to be_frozen
      expect(scaffold.encoding).to eq(Encoding::UTF_8)
    end

    it 're-reads when SCAFFOLD_PATH is stubbed to a different file' do
      Dir.mktmpdir do |dir|
        first = File.join(dir, 'first.md')
        second = File.join(dir, 'second.md')
        File.write(first, "first scaffold\n")
        File.write(second, "second scaffold\n")
        stub_const('AgentCouncil::Harnesses::SCAFFOLD_PATH', first)
        expect(described_class.scaffold_text).to eq("first scaffold\n")
        stub_const('AgentCouncil::Harnesses::SCAFFOLD_PATH', second)
        expect(described_class.scaffold_text).to eq("second scaffold\n")
      end
    end

    # Under Claude Code's sandbox the scratch dir itself is read-only, but
    # $TMPDIR (a dir inside it) is writable, so agents are sent there.
    it 'points agents at $TMPDIR for scratch space, not at a path' do
      expect(scaffold).to include('$TMPDIR')
      expect(scaffold).not_to include('agent-council-') # Dir.mktmpdir's prefix
    end

    # Safety-critical invariants; deliberate rewording should update these.
    it 'states the read-only rules' do
      expect(scaffold).to match(/do not modify/i)
      expect(scaffold).to match(/do not act outside this machine/i) # agents may have MCP tools that write
      expect(scaffold).to match(/test suites/i) # no stateful commands...
      expect(scaffold).to match(/unless the user's prompt explicitly permits/i) # ...unless the prompt allows
    end

    it 'requires the analysis as the final message, not a file' do
      expect(scaffold).to match(/final message/i)
    end
  end
end
