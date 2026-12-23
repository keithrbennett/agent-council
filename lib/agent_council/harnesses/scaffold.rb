# frozen_string_literal: true

# AgentCouncil::Harnesses::SCAFFOLD_PATH and .scaffold_text — the read-only
# scaffolding every harness gives its agents (passed by file path for pi,
# Claude Code, OhMyPi, and OpenCode; inline in argv for Codex; prepended to
# the prompt for Antigravity, Copilot, Cursor Agent, and Muse Code).
# Required by Harness (harnesses/harness.rb), so each harness has it without
# the harness registry (lib/agent_council/harnesses.rb), which requires the
# harnesses, and without requiring agent_council.rb.

module AgentCouncil
  module Harnesses
    # Path to the shipped read-only scaffolding template. Resolved relative
    # to this file so harnesses can be required standalone without
    # agent_council.rb.
    SCAFFOLD_PATH = File.expand_path('../templates/scaffold.md', __dir__).freeze

    # Scaffolding given to every harness's agents, identical for every agent.
    # It names the scratch dir as $TMPDIR, not by path: Claude Code's sandbox
    # makes the dir itself read-only and points TMPDIR at a writable dir
    # inside it. Read as UTF-8 and cached per path (frozen) so specs stubbing
    # SCAFFOLD_PATH stay isolated.
    module_function def scaffold_text
      path = SCAFFOLD_PATH
      return @scaffold_text if @scaffold_text_path == path && @scaffold_text

      @scaffold_text = File.read(path, encoding: Encoding::UTF_8).freeze
      @scaffold_text_path = path
      @scaffold_text
    end
  end
end
