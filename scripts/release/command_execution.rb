# frozen_string_literal: true

require 'open3'
require 'shellwords'
require_relative 'release_metadata'

module AgentCouncil
  module Release
    module CommandExecution
      def run_command(cmd, print_output: false)
        print_output ? run_streamed(cmd) : run_captured(cmd)
      end

      # Runs a command attached to the current terminal (TTY), e.g. `gh run watch`.
      def run_interactive(cmd)
        puts "→ #{command_display(cmd)}"
        result = cmd.is_a?(Array) ? Kernel.system(*cmd) : Kernel.system(cmd)
        Release.abort_with("Command not found: #{command_display(cmd)}") if result.nil?
        Release.abort_with("Command failed: #{command_display(cmd)}") unless result
      end

      private def run_streamed(cmd)
        puts "→ #{command_display(cmd)}"
        output = +''
        status = nil

        begin
          popen_command(cmd) do |stdin, stdout_err, wait_thr|
            stdin.close
            stdout_err.each do |line|
              print line
              output << line
            end
            status = wait_thr.value
          end
        rescue Errno::ENOENT
          Release.abort_with("Command not found: #{command_display(cmd)}")
        end

        Release.abort_with("Command failed: #{command_display(cmd)}") unless status&.success?

        output.strip
      end

      private def run_captured(cmd)
        begin
          stdout, stderr, status = capture_command(cmd)
        rescue Errno::ENOENT
          Release.abort_with("Command not found: #{command_display(cmd)}")
        end

        unless status.success?
          detail = stderr.strip.empty? ? '' : "\n#{stderr.strip}"
          Release.abort_with("Command failed: #{command_display(cmd)}#{detail}")
        end

        stdout.strip
      end

      private def popen_command(cmd, &)
        cmd.is_a?(Array) ? Open3.popen2e(*cmd, &) : Open3.popen2e(cmd, &)
      end

      private def capture_command(cmd)
        cmd.is_a?(Array) ? Open3.capture3(*cmd) : Open3.capture3(cmd)
      end

      private def command_display(cmd)
        cmd.is_a?(Array) ? Shellwords.join(cmd) : cmd.to_s
      end
    end
  end
end
