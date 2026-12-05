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

  # Second push-to-talk key: instead of typing the transcription, open a new
  # terminal window running an interactive Claude Code session whose first
  # prompt is what was said. The window closes when the session is exited.
  claudeCfg = cfg.claude;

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

        cd ${escapeShellArg claudeCfg.workingDirectory}
        exec ${config.djh.hyprland.terminal} ${pkgs.claude-code}/bin/claude \
          --name "voice: ''${text:0:50}" \
          --permission-mode ${claudeCfg.permissionMode} \
          --append-system-prompt ${escapeShellArg claudeCfg.systemPrompt} \
          "$text"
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

      workingDirectory = mkOption {
        type = types.str;
        default = "${config.home.homeDirectory}/.config/home-manager";
        description = "Directory the Claude session starts in.";
      };

      permissionMode = mkOption {
        type = types.enum [ "acceptEdits" "auto" "bypassPermissions" "dontAsk" "manual" "plan" ];
        default = "auto";
        description = ''
          Claude Code permission mode. "auto" lets a classifier approve routine
          actions and block risky ones, so a spoken request is not interrupted
          by prompts for every edit but still has a safety check.
        '';
      };

      systemPrompt = mkOption {
        type = types.str;
        default = ''
          This request was dictated by voice and transcribed by speech-to-text, so expect small transcription errors and act on the most plausible reading. Make the change directly rather than asking for confirmation unless the request is genuinely ambiguous, and end with a one-sentence summary of what you did.
        '';
        description = "Text appended to the Claude Code system prompt for voice sessions.";
      };
    };
  };

  config = mkIf cfg.enable {
    home.packages = [ package ];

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
