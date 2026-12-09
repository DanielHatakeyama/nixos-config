{ config, lib, ... }:

with lib;

# chat <request...>
#   Turn a natural-language request into a shell command with Claude and place
#   it on the next prompt line, so Enter runs it and nothing runs unreviewed.
#   It is a zsh function rather than a script so that the pushed command
#   (`cd`, `export`, ...) acts on the interactive shell.
let
  cfg = config.djh.chat;
  claude = getExe config.programs.claude-code.package;
in
{
  options.djh.chat = {
    enable = mkEnableOption "chat - natural-language to shell command via Claude";
  };

  config = mkIf cfg.enable {
    programs.zsh.initContent = mkAfter ''
      chat() {
        if (( $# == 0 )); then
          print -u2 "usage: chat <what you want to do>"
          return 1
        fi

        local cmd
        cmd=$(${claude} -p --model haiku --tools "" --no-session-persistence \
          --system-prompt "You translate a request into one shell command for zsh on NixOS. Reply with the command only: no explanation, no markdown, no code fences. Use && or ; for multi-step requests. Expand ~ and relative paths against the given working directory." \
          "Working directory: $PWD
      Request: $*") || return

        # Strip code fences in case the model adds them anyway.
        cmd=$(print -r -- "$cmd" | sed -e '/^```/d')
        [[ -n $cmd ]] || { print -u2 "chat: no command produced"; return 1; }

        print -z -- "$cmd"
      }
    '';
  };
}
