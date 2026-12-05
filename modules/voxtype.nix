{ config, lib, pkgs, ... }:

with lib;

# Local push-to-talk dictation: hold a key, speak, release, and the
# transcription is typed into the focused window. Fully offline (whisper.cpp).
#
# The key is bound in Hyprland (bind on press, bindr on release) rather than
# through voxtype's built-in evdev hotkey: Wayland clients cannot grab global
# keys, and the compositor is the one place that sees press and release.
let
  cfg = config.djh.voxtype;

  # Fetched by Nix so the model is part of the generation instead of an
  # imperative `voxtype setup model` download into ~/.local/share.
  modelHashes = {
    "tiny.en" = "sha256-kh5M+Ghv3Zk9zQgaXaW2w2W/3hFi5ysI11rHUomSCx8=";
    "base.en" = "sha256-oDd5yG3zMjB19eeWyyzlAp8A7Ihp7uP9+4l6/jbG0AI=";
    "small.en" = "sha256-xhONbVjsyDIgl+D5h8MvG+i7ChhTKj+I9zTRu/nEHl0=";
  };

  model = pkgs.fetchurl {
    url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-${cfg.model}.bin";
    hash = modelHashes.${cfg.model};
  };

  # The stock nixpkgs build compiles ggml without SIMD, which made even
  # base.en take ~20s per clip on CPU. Vulkan runs on the Intel iGPU and
  # brings small.en down to a few seconds and base.en to about one.
  package = pkgs.voxtype.override { vulkanSupport = true; };

  voxtype = "${package}/bin/voxtype";

  settingsFormat = pkgs.formats.toml { };

  # Saying "enter" as the last word presses Return after the text is typed.
  # Whisper always punctuates (e.g. "Fix the bug, enter."), so the trailing
  # word is matched with its punctuation and replaced by a newline, which the
  # typer sends as Return. Only a trailing, whole-word "enter" counts, so
  # "I want to enter the building" is typed as spoken. Leading and trailing
  # whitespace is trimmed here because post_process.trim is off (it would
  # otherwise strip the newline).
  sed = "${pkgs.gnused}/bin/sed";
  enterPostProcess = pkgs.writeShellScript "voxtype-enter" ''
    text="$(cat | ${sed} -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    stripped="$(printf '%s' "$text" | ${sed} -E 's/[[:space:]]+\<enter\>[[:space:][:punct:]]*$//I; s/^[[:space:][:punct:]]*enter[[:space:][:punct:]]*$//I')"
    if [ "$stripped" != "$text" ]; then
      # Drop the comma whisper puts before the spoken word ("Fix it, enter.").
      printf '%s\n' "$(printf '%s' "$stripped" | ${sed} -E 's/[[:space:],]+$//')"
    else
      printf '%s' "$text"
    fi
  '';

  # Second push-to-talk key: instead of typing the transcription, route it.
  #
  # A headless Claude Code session (the "router", started in the repo's
  # voice/ directory, whose CLAUDE.md describes the routes) handles requests
  # it is explicitly allowed to: Hyprland actions and the `lights` wrapper.
  # Its permissions (voice/.claude/settings.json) allow nothing else, so it
  # cannot write, delete or install anything regardless of what was heard.
  #
  # Anything blocked, or anything the router escalates itself, opens a normal
  # visible Claude Code session instead, so changes are never made silently.
  claudeCfg = cfg.claude;

  # Opens the visible session. Used by the router (it is on PATH for it) and
  # by voiceAgent below as a deterministic fallback: the model is told to
  # escalate, but whether it did is checked by code, not trusted.
  voiceEscalate = pkgs.writeShellScriptBin "voice-escalate" ''
    request="$*"
    [ -n "$request" ] || exit 2
    touch "''${XDG_RUNTIME_DIR:-/tmp}/voice-escalated"
    cd ${escapeShellArg claudeCfg.escalationDirectory}
    # setsid -f returns at once; the router must not wait for the window.
    exec ${pkgs.util-linux}/bin/setsid -f ${config.djh.hyprland.terminal} \
      ${pkgs.claude-code}/bin/claude \
      --name "voice: ''${request:0:50}" \
      --append-system-prompt ${escapeShellArg claudeCfg.escalationPrompt} \
      "$request"
  '';

  # Runs the headless router for one request and escalates if it was blocked.
  voiceAgent = pkgs.writeShellScript "voice-agent" ''
    export PATH="${voiceEscalate}/bin:${makeBinPath [ pkgs.jq pkgs.libnotify ]}:$PATH"
    text="$1"
    marker="''${XDG_RUNTIME_DIR:-/tmp}/voice-escalated"
    rm -f "$marker"

    echo "request: $text"

    # Lights are forwarded verbatim and without any model in the loop: no
    # decisions are made and nothing runs on this computer except the
    # `lights` wrapper, which sends the words to the Pi. Matching on the
    # words (including the "lice"/"lites" mishearings) is deliberately
    # crude; anything it misses goes to the router, whose instructions say
    # the same thing.
    if printf '%s' "$text" | ${pkgs.gnugrep}/bin/grep -qiE '\b(lights?|lites?|lighting|lamps?|lice)\b'; then
      echo "lights: forwarding verbatim"
      status=0
      reply="$(lights "$text" 2>&1)" || status=$?
      echo "reply: $reply"
      if [ "$status" -ne 0 ]; then
        notify-send -u low "Lights request failed" "$reply"
      elif [ ${boolToString claudeCfg.notifyResult} = true ]; then
        notify-send -u low "Lights" "$reply"
      fi
      exit 0
    fi

    cd ${escapeShellArg claudeCfg.routerDirectory}
    status=0
    out="$(${pkgs.claude-code}/bin/claude -p "$text" \
      --permission-mode dontAsk \
      --model ${claudeCfg.routerModel} \
      --output-format json \
      --name "voice-router" < /dev/null 2>&1)" || status=$?

    denials="$(printf '%s' "$out" | jq -r '.permission_denials | length' 2>/dev/null || echo 0)"
    result="$(printf '%s' "$out" | jq -r '.result // empty' 2>/dev/null || true)"
    echo "result: $result"

    # Blocked actions mean the request needs a visible session. If the router
    # already escalated (the marker), do not open a second window.
    if [ "$denials" -gt 0 ] && [ ! -e "$marker" ]; then
      echo "blocked actions ($denials), escalating"
      voice-escalate "$text"
    elif [ "$status" -ne 0 ]; then
      echo "router failed with status $status: $out"
      notify-send -u low "Voice request failed" "$text"
    elif [ ${boolToString claudeCfg.notifyResult} = true ] && [ -n "$result" ]; then
      notify-send -u low "Voice" "$result"
    fi
  '';

  # `record start --file=` redirects only that one recording to a file, so the
  # normal typing keybind and this one share a single daemon and model.
  voiceClaude = pkgs.writeShellScript "voxtype-claude" ''
    file="''${XDG_RUNTIME_DIR:-/tmp}/voxtype-claude.txt"

    case "$1" in
      start)
        rm -f "$file"
        exec ${voxtype} record start --file="$file"
        ;;
      stop)
        ${voxtype} record stop
        # The daemon writes the file once transcription finishes; an empty
        # recording never writes it, so give up after 20s.
        for _ in $(seq 200); do
          [ -s "$file" ] && break
          sleep 0.1
        done
        sleep 0.2
        text="$(cat "$file" 2>/dev/null || true)"
        rm -f "$file"
        [ -n "$text" ] || exit 0

        # Detached so the key script ends at once; output goes to the journal
        # (`journalctl --user -t voice-agent`).
        exec ${pkgs.util-linux}/bin/setsid -f \
          ${pkgs.systemd}/bin/systemd-cat -t voice-agent ${voiceAgent} "$text"
        ;;
    esac
  '';
in
{
  options.djh.voxtype = {
    enable = mkEnableOption "voxtype local push-to-talk dictation";

    model = mkOption {
      type = types.enum (attrNames modelHashes);
      default = "base.en";
      description = "Whisper model: smaller is faster, larger is more accurate.";
    };

    # Hyprland modifier names are post-xkb: kb_options swaps Alt and Super
    # (altwin:swap_alt_win), so the laptop's Copilot key, which sends
    # Meta+Shift+F23, arrives as ALT_SHIFT+F23.
    bindMods = mkOption {
      type = types.str;
      default = "ALT_SHIFT";
      description = "Hyprland modifier string for the push-to-talk bind.";
    };

    bindKey = mkOption {
      type = types.str;
      default = "F23";
      description = "Hyprland key name for the push-to-talk bind.";
    };

    claude = {
      enable = mkEnableOption "a second push-to-talk key that opens a new Claude Code session in a terminal, starting with the transcription";

      # The physical Right Alt key; altwin:swap_alt_win makes it Super_R. A
      # bare modifier is bound with `bind` for press and `bindri` for release:
      # plain `bindr` never fires for modifier keys because the modifier
      # state has already changed by the time the release is matched.
      bindMods = mkOption {
        type = types.str;
        default = "";
        description = "Hyprland modifier string for the Claude bind (empty for a bare key).";
      };

      bindKey = mkOption {
        type = types.str;
        default = "Super_R";
        description = "Hyprland key name for the Claude bind.";
      };

      # The router's CLAUDE.md and permissions are plain files in the repo
      # (not store paths) so that a visible session can add routes to them
      # and the change is committed like any other.
      routerDirectory = mkOption {
        type = types.str;
        default = "${config.home.homeDirectory}/.config/home-manager/voice";
        description = "Directory the headless router starts in; holds its CLAUDE.md and .claude/settings.json.";
      };

      escalationDirectory = mkOption {
        type = types.str;
        default = "${config.home.homeDirectory}/.config/home-manager";
        description = "Directory escalated (visible) sessions start in.";
      };

      routerModel = mkOption {
        type = types.str;
        default = "haiku";
        description = ''
          Model for the router. A small fast model is enough because the
          router only classifies and runs allowlisted commands; what it may
          do is bounded by permissions, not by the model's judgement.
        '';
      };

      notifyResult = mkOption {
        type = types.bool;
        default = false;
        description = "Show the router's one-line reply as a desktop notification. Failures always notify.";
      };

      escalationPrompt = mkOption {
        type = types.str;
        default = ''
          This request was dictated by voice and transcribed by speech-to-text, so expect small transcription errors and act on the most plausible reading. It was escalated from the headless voice router because it needs a visible session: the user is watching and will approve actions. If the user asks you to remember a route or rule for voice requests, add it to ~/.config/home-manager/voice/CLAUDE.md, and widen ~/.config/home-manager/voice/.claude/settings.json only for exactly the commands the new route needs.
        '';
        description = "Text appended to the system prompt of escalated sessions.";
      };
    };
  };

  config = mkIf cfg.enable {
    home.packages = [ package ] ++ optional claudeCfg.enable voiceEscalate;

    xdg.configFile."voxtype/config.toml".source = settingsFormat.generate "voxtype-config.toml" {
      state_file = "auto";
      # Hotkey handling lives in Hyprland, see the header comment.
      hotkey.enabled = false;
      whisper = {
        model = "${model}";
        language = "en";
      };
      output = {
        mode = "type";
        fallback_to_clipboard = true;
        post_process = {
          command = "${enterPostProcess}";
          trim = false;
        };
        # Notifications are off: the typed text is the feedback, and the
        # popups clash with the dunst styling.
        notification = {
          on_recording_start = false;
          on_recording_stop = false;
          on_transcription = false;
          on_no_speech = false;
        };
      };
    };

    systemd.user.services.voxtype = {
      Unit = {
        Description = "voxtype push-to-talk dictation daemon";
        # Without this a config change does not restart the daemon (the unit
        # itself is unchanged), so edits silently do nothing until relogin.
        X-Restart-Triggers = [ "${config.xdg.configFile."voxtype/config.toml".source}" ];
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${voxtype} daemon";
        Restart = "on-failure";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    wayland.windowManager.hyprland.settings = {
      bind = [ "${cfg.bindMods}, ${cfg.bindKey}, exec, ${voxtype} record start" ]
        ++ optional claudeCfg.enable
        "${claudeCfg.bindMods}, ${claudeCfg.bindKey}, exec, ${voiceClaude} start";
      bindr = [ "${cfg.bindMods}, ${cfg.bindKey}, exec, ${voxtype} record stop" ];
      bindri = optional claudeCfg.enable
        "${claudeCfg.bindMods}, ${claudeCfg.bindKey}, exec, ${voiceClaude} stop";
    };
  };
}
