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

  # Parakeet TDT 0.6b v2 (English, int8), pinned to one revision.
  parakeetModel = pkgs.linkFarm "parakeet-tdt-0.6b-v2-int8" (mapAttrsToList
    (name: hash: {
      inherit name;
      path = pkgs.fetchurl {
        url = "https://huggingface.co/istupakov/parakeet-tdt-0.6b-v2-onnx/resolve/0bbb45a3365852604aef28b538a8f066f4ccaa85/${name}";
        inherit hash;
      };
    })
    {
      "config.json" = "sha256-ZmkDx2uXmMrywhCv1PbNYLCKjb+YAOyNejvA0hSKxGY=";
      "decoder_joint-model.int8.onnx" = "sha256-pEn0ms1ol51BhlHdLctzfMDxvwIl4AninuMmNU7b99M=";
      "encoder-model.int8.onnx" = "sha256-PgWB/aarhDiItR5W1+54ttW8MjfsETrx9zLR1ShqoVU=";
      "nemo128.onnx" = "sha256-qf3hSG6/zAjzKNda1GEMZ4Nf6ljHO6V+Mgmm9s8Bnp8=";
      "vocab.txt" = "sha256-7BgrcN1CETr/bFNyx1ysWMlSRD6yIyL1e71/U5d9SX0=";
    });

  parakeet = cfg.engine == "parakeet";

  # The stock nixpkgs build compiles ggml without SIMD, which made even
  # base.en take ~20s per clip on CPU. Vulkan runs on the Intel iGPU and
  # brings small.en down to a few seconds and base.en to about one.
  # Parakeet needs the ONNX build, which runs on the CPU.
  package = if parakeet then pkgs.voxtype-onnx else pkgs.voxtype.override { vulkanSupport = true; };

  voxtype = "${package}/bin/voxtype";

  settingsFormat = pkgs.formats.toml { };

  # Speaking only key names ("escape", "control shift t") presses them instead
  # of typing the words; anything else is typed as spoken. The keys are sent by
  # Hyprland rather than as typed text, because terminal UIs such as Claude
  # Code read a typed burst as a paste. The script prints nothing in that case,
  # which only works because fallback_on_empty is off: otherwise voxtype would
  # type the original words.
  keysPostProcess = getExe (pkgs.writeShellApplication {
    name = "voxtype-keys";
    runtimeInputs = with pkgs; [ coreutils gnused jq hyprland ];
    text = builtins.readFile ../scripts/voice-keys.sh;
  });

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
    runtime="''${XDG_RUNTIME_DIR:-/tmp}"
    marker="$runtime/voice-escalated"
    rm -f "$marker"

    echo "request: $text"

    # Lights are forwarded verbatim and without any model in the loop: no
    # decisions are made and nothing runs on this computer except the
    # `lights` wrapper, which sends the words to the Pi. Matching on words is
    # deliberately crude (see claude.lightsPattern): a lights request that
    # does not match here reaches the router, which cannot do it and would
    # open a visible session for nothing.
    if printf '%s' "$text" | ${pkgs.gnugrep}/bin/grep -qiE ${escapeShellArg claudeCfg.lightsPattern}; then
      echo "lights: forwarding verbatim"
      status=0
      # One lights request at a time: the Pi timed out after 60s when several
      # were sent in quick succession. flock queues them in order.
      reply="$(${pkgs.util-linux}/bin/flock -w 300 "$runtime/voice-lights.lock" lights "$text" 2>&1)" || status=$?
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

  # Push-to-talk wrapper shared by both keys: `ptt <type|route> <start|stop>`.
  #
  # The voxtype daemon ignores a new recording while it is still transcribing
  # the previous one, so a press made too soon used to do nothing. `start`
  # therefore waits (up to 10s) for the daemon to go idle and then records;
  # a press that cannot start in time is dropped. A release that arrives
  # while `start` is still waiting cancels it, so the recording never begins
  # after the key is already up.
  #
  # `route` redirects only that one recording to a unique file with
  # `record start --file=`, then hands the text to the router. The file name
  # is unique per press so an overlapping request cannot clobber it.
  ptt = pkgs.writeShellScript "voxtype-ptt" ''
    mode="$1"
    action="$2"
    runtime="''${XDG_RUNTIME_DIR:-/tmp}"
    pending="$runtime/voxtype-$mode.pending"
    cancel="$runtime/voxtype-$mode.cancel"
    current="$runtime/voxtype-$mode.current"

    case "$action" in
      start)
        rm -f "$cancel"
        touch "$pending"

        # A recording still open means its release was missed; end it.
        if [ "$(${voxtype} status)" = recording ]; then
          ${voxtype} record cancel
          sleep 0.3
        fi

        for _ in $(seq 100); do
          [ -e "$cancel" ] && break
          [ "$(${voxtype} status)" = idle ] && break
          sleep 0.1
        done

        if [ -e "$cancel" ] || [ "$(${voxtype} status)" != idle ]; then
          rm -f "$pending" "$cancel"
          exit 0
        fi
        rm -f "$pending"

        if [ "$mode" = route ]; then
          file="$runtime/voxtype-route.$(date +%s%N).txt"
          printf '%s' "$file" > "$current"
          exec ${voxtype} record start --file="$file"
        fi
        exec ${voxtype} record start
        ;;

      stop)
        # Released before recording began: cancel the pending start.
        if [ -e "$pending" ]; then
          touch "$cancel"
          exit 0
        fi

        if [ "$mode" = type ]; then
          exec ${voxtype} record stop
        fi

        file="$(cat "$current" 2>/dev/null || true)"
        [ -n "$file" ] || exit 0
        ${voxtype} record stop
        # The daemon writes the file once transcription finishes; an empty
        # recording never writes it, so give up after 20s.
        for _ in $(seq 200); do
          [ -s "$file" ] && break
          sleep 0.1
        done
        sleep 0.2
        text="$(cat "$file" 2>/dev/null || true)"
        rm -f "$file" "$file.done"
        [ -n "$text" ] || exit 0

        # Detached so the key script ends at once; output goes to the journal
        # (`journalctl --user -t voice-agent`).
        exec ${pkgs.util-linux}/bin/setsid -f \
          ${pkgs.systemd}/bin/systemd-cat -t voice-agent ${voiceAgent} "$text"
        ;;
    esac
  '';

  # Holding both mouse buttons at once acts as the Claude key. Hyprland has no
  # chords, so the buttons report their events here and this keeps the state.
  #
  # Whichever button goes down second starts the chord: the second button is
  # the back one when the forward button was held first (its dictation is
  # cancelled), and the forward one, bound inside the mousewm submap, when
  # the back button was held first. A file holds how many buttons of a running
  # chord are still down. The first release ends the recording and the
  # second only clears the state, so neither release can be mistaken for a
  # plain dictation stop. A state file older than five minutes is ignored in
  # case a release was missed.
  mouseVoice = pkgs.writeShellScript "mouse-voice" ''
    event="$1"
    runtime="''${XDG_RUNTIME_DIR:-/tmp}"
    chord="$runtime/voxtype-chord"

    chord_active() {
      [ -n "$(${pkgs.findutils}/bin/find "$chord" -mmin -5 2>/dev/null)" ]
    }

    # A button of a running chord came up; fails if no chord is running.
    chord_release() {
      chord_active || return 1
      if [ "$(cat "$chord")" -le 1 ]; then
        rm -f "$chord"
      else
        echo 1 > "$chord"
        ${ptt} route stop
      fi
    }

    chord_start() {
      echo 2 > "$chord"
      [ -e "$runtime/voxtype-type.pending" ] && touch "$runtime/voxtype-type.cancel"
      exec ${ptt} route start
    }

    case "$event" in
      dictate-down) exec ${ptt} type start ;;
      dictate-up) chord_release || exec ${ptt} type stop ;;
      # Short wait so a dictation started by a near-simultaneous press has
      # registered before it is looked for.
      chord-down)
        sleep 0.08
        if [ -e "$runtime/voxtype-type.pending" ] || [ "$(${voxtype} status)" = recording ]; then
          chord_start
        fi
        ;;
      chord-up) chord_release || true ;;
      chord-down-held) chord_start ;;
    esac
  '';
  chordOn = cfg.mouseButton != null && cfg.chordButton != null && claudeCfg.enable;
in
{
  options.djh.voxtype = {
    enable = mkEnableOption "voxtype local push-to-talk dictation";

    engine = mkOption {
      type = types.enum [ "parakeet" "whisper" ];
      default = "parakeet";
      description = "Speech recognition engine.";
    };

    model = mkOption {
      type = types.enum (attrNames modelHashes);
      default = "base.en";
      description = "Model for the whisper engine: smaller is faster, larger is more accurate.";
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

    # A bound button is consumed by Hyprland, so it stops reaching applications.
    mouseButton = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "mouse:276";
      description = "Mouse button that also acts as the push-to-talk key, or null for none.";
    };

    chordButton = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "mouse:275";
      description = ''
        Second mouse button. Holding it together with mouseButton acts as the
        Claude key. Needs mouseButton and claude.enable; null for no chord.
      '';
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

      # Whisper often mishears "lights" ("site", "lice"), and a request may
      # name only the room or the fixture ("make the living room cozy"), so
      # the pattern covers rooms, fixtures and common verbs as well. A false
      # match is cheap (the lights system replies that it is not a lights
      # request); a miss opens a visible session for nothing.
      lightsPattern = mkOption {
        type = types.str;
        default = "\\b(lights?|lites?|lighting|lice|sites?|lamps?|bulbs?|bedside|living room|bedroom|kitchen|bathroom|office|hallway|dim|brighter|warmer|cozy|party|ceiling fans?)\\b";
        description = "Case-insensitive extended regex; a transcript that matches is sent verbatim to the lights command.";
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

    xdg.configFile."voxtype/config.toml".source = settingsFormat.generate "voxtype-config.toml" ({
      state_file = "auto";
      # Hotkey handling lives in Hyprland, see the header comment.
      hotkey.enabled = false;
      inherit (cfg) engine;
    } // (if parakeet then {
      parakeet = {
        model = "${parakeetModel}";
        model_type = "tdt";
      };
    } else {
      whisper = {
        model = "${model}";
        language = "en";
      };
    }) // {
      output = {
        mode = "type";
        fallback_to_clipboard = true;
        post_process = {
          command = "${keysPostProcess}";
          trim = false;
          fallback_on_empty = false;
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
    });

    # Bar indicator for the voice keys (placed and styled in hyprland.nix).
    # Empty text hides the module, so it only shows while in use.
    programs.waybar.settings.mainBar."custom/voice" = {
      exec = "${voxtype} status --follow --format json";
      return-type = "json";
      format = "{icon}";
      format-icons = { idle = ""; recording = "󰍬"; transcribing = "󰔟"; };
      tooltip = false;
      restart-interval = 2;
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

    wayland.windowManager.hyprland = {
      settings = {
        bind = [ "${cfg.bindMods}, ${cfg.bindKey}, exec, ${ptt} type start" ]
          ++ optional (cfg.mouseButton != null)
          ", ${cfg.mouseButton}, exec, ${if chordOn then "${mouseVoice} dictate-down" else "${ptt} type start"}"
          ++ optional chordOn ", ${cfg.chordButton}, exec, ${mouseVoice} chord-down"
          ++ optional claudeCfg.enable
          "${claudeCfg.bindMods}, ${claudeCfg.bindKey}, exec, ${ptt} route start";
        bindr = [ "${cfg.bindMods}, ${cfg.bindKey}, exec, ${ptt} type stop" ]
          ++ optional (cfg.mouseButton != null)
          ", ${cfg.mouseButton}, exec, ${if chordOn then "${mouseVoice} dictate-up" else "${ptt} type stop"}"
          ++ optional chordOn ", ${cfg.chordButton}, exec, ${mouseVoice} chord-up";
        bindri = optional claudeCfg.enable
          "${claudeCfg.bindMods}, ${claudeCfg.bindKey}, exec, ${ptt} route stop";
      };

      # With the chord button already held, Hyprland is in the mousewm submap
      # (modules/hyprland.nix), where only binds placed in it are seen.
      extraConfig = mkIf chordOn ''
        submap = mousewm
        bind = , ${cfg.mouseButton}, exec, ${mouseVoice} chord-down-held
        bindr = , ${cfg.mouseButton}, exec, ${mouseVoice} chord-up
        submap = reset
      '';
    };
  };
}
