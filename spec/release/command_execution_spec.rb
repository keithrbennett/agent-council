# frozen_string_literal: true

require 'spec_helper'
require 'rbconfig'
require_relative '../../scripts/release/command_execution'

RSpec.describe AgentCouncil::Release::CommandExecution do
  let(:runner) do
    Class.new do
      include AgentCouncil::Release::CommandExecution
    end.new
  end

  describe '#run_command' do
    it 'captures and strips stdout when print_output is false' do
      out = runner.run_command([RbConfig.ruby, '-e', 'puts " hello "'], print_output: false)
      expect(out).to eq('hello')
    end

    it 'streams output and closes child stdin when print_output is true' do
      cmd = [RbConfig.ruby, '-e', 'puts "got:" + $stdin.read.bytesize.to_s']
      out = nil
      expect { out = runner.run_command(cmd, print_output: true) }
        .to output(/got:0/).to_stdout
      expect(out).to eq('got:0')
    end

    it 'exits nonzero with stderr when a captured command fails' do
      cmd = [RbConfig.ruby, '-e', 'warn "boom"; exit 2']
      expect { runner.run_command(cmd, print_output: false) }
        .to output(/ERROR: Command failed:.*boom/m).to_stderr
        .and raise_error(SystemExit)
    end

    it 'aborts when a streamed command fails' do
      cmd = [RbConfig.ruby, '-e', 'puts "failing"; exit 1']
      expect { runner.run_command(cmd, print_output: true) }
        .to output(/failing/).to_stdout
        .and output(/ERROR: Command failed:/).to_stderr
        .and raise_error(SystemExit)
    end

    it 'aborts with Command not found on Errno::ENOENT' do
      expect { runner.run_command(['nonexistent-release-cmd-xyz'], print_output: false) }
        .to output(/ERROR: Command not found: nonexistent-release-cmd-xyz/).to_stderr
        .and raise_error(SystemExit)

      expect { runner.run_command(['nonexistent-release-cmd-xyz'], print_output: true) }
        .to output.to_stdout
        .and output(/ERROR: Command not found: nonexistent-release-cmd-xyz/).to_stderr
        .and raise_error(SystemExit)
    end
  end

  describe '#run_interactive' do
    it 'runs an array command via Kernel.system' do
      allow(Kernel).to receive(:system).with('gh', 'run', 'watch').and_return(true)
      expect { runner.run_interactive(%w[gh run watch]) }.to output("→ gh run watch\n").to_stdout
      expect(Kernel).to have_received(:system).with('gh', 'run', 'watch')
    end

    it 'runs a string command via Kernel.system' do
      allow(Kernel).to receive(:system).with('echo hi').and_return(true)
      expect { runner.run_interactive('echo hi') }.to output("→ echo hi\n").to_stdout
      expect(Kernel).to have_received(:system).with('echo hi')
    end

    it 'runs the command via system and succeeds on exit 0' do
      expect { runner.run_interactive([RbConfig.ruby, '-e', 'exit 0']) }
        .to output(/→ /).to_stdout
    end

    it 'aborts on nonzero exit status' do
      expect { runner.run_interactive([RbConfig.ruby, '-e', 'exit 1']) }
        .to output(/→ /).to_stdout
        .and output(/ERROR: Command failed:/).to_stderr
        .and raise_error(SystemExit)
    end

    it 'aborts when the command is not found' do
      expect { runner.run_interactive(['nonexistent-release-cmd-xyz']) }
        .to output(/→ /).to_stdout
        .and output(/ERROR: Command not found: nonexistent-release-cmd-xyz/).to_stderr
        .and raise_error(SystemExit)
    end
  end
end
