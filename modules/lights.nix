{ config, lib, pkgs, ... }:

with lib;

# `lights "natural language request"` -> short text reply.
#
# Sends the request over SSH to a headless Claude session on the Pi that
# controls the lamps (see ask.sh in home-assistant-project on the Pi). The
# wrapper owns the host, the PATH workaround (non-interactive SSH lacks
# ~/.local/bin, where `claude` lives), and the timeouts, so keybinds, voice
# and agents only ever call `lights`.
let
  cfg = config.djh.lights;

  lights = pkgs.writeShellApplication {
    name = "lights";
    runtimeInputs = [ pkgs.openssh pkgs.libnotify pkgs.coreutils ];
    text = ''
      notify=0
      if [ "''${1:-}" = "-n" ] || [ "''${1:-}" = "--notify" ]; then
        notify=1
        shift
      fi
      if [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
        echo 'usage: lights [-n] "request"   (or: echo "request" | lights [-n])'
        echo '  -n  also show the reply as a desktop notification'
        exit 0
      fi

      if [ $# -gt 0 ]; then prompt="$*"; else prompt="$(cat)"; fi
      if [ -z "$prompt" ]; then
        echo 'usage: lights [-n] "request"' >&2
        exit 2
      fi

      # Request goes over stdin, not argv, so quotes in dictated text can't
      # break the remote command line.
      status=0
      # shellcheck disable=SC2016  # $HOME/$PATH must expand on the Pi, not here
      reply="$(printf '%s' "$prompt" | timeout ${toString cfg.timeout} ssh \
        -o ConnectTimeout=${toString cfg.connectTimeout} \
        -o BatchMode=yes \
        -o ServerAliveInterval=5 -o ServerAliveCountMax=2 \
        ${cfg.user}@${cfg.host} \
        'PATH=$HOME/.local/bin:$PATH ${cfg.askScript}')" || status=$?

      if [ "$status" -ne 0 ]; then
        case "$status" in
          124) reply="lights: timed out after ${toString cfg.timeout}s waiting for ${cfg.host}" ;;
          255) reply="lights: could not reach ${cfg.host} (SSH failed)" ;;
          *)   reply="lights: request failed (exit $status)" ;;
        esac
        echo "$reply" >&2
        [ "$notify" = 1 ] && notify-send -u critical "Lights" "$reply"
        exit "$status"
      fi

      echo "$reply"
      if [ "$notify" = 1 ]; then notify-send "Lights" "$reply"; fi
    '';
  };
in
{
  options.djh.lights = {
    enable = mkEnableOption "lights - natural-language lamp control via the Pi";
    host = mkOption { type = types.str; default = "djpi"; };
    user = mkOption { type = types.str; default = "alarm"; };
    askScript = mkOption {
      type = types.str;
      default = "/home/alarm/code/home-assistant-project/ask.sh";
    };
    connectTimeout = mkOption { type = types.int; default = 10; };
    timeout = mkOption {
      type = types.int;
      default = 60;
      description = "Overall seconds to wait for a reply before giving up.";
    };
  };

  config = mkIf cfg.enable {
    home.packages = [ lights ];
  };
}
