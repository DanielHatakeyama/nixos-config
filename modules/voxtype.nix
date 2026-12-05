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
  model = pkgs.fetchurl {
    url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin";
    hash = "sha256-xhONbVjsyDIgl+D5h8MvG+i7ChhTKj+I9zTRu/nEHl0=";
  };

  # The stock nixpkgs build compiles ggml without SIMD, which made even
  # base.en take ~20s per clip on CPU. Vulkan runs on the Intel iGPU and
  # brings small.en down to a few seconds.
  package = pkgs.voxtype.override { vulkanSupport = true; };

  voxtype = "${package}/bin/voxtype";

  settingsFormat = pkgs.formats.toml { };
in
{
  options.djh.voxtype = {
    enable = mkEnableOption "voxtype local push-to-talk dictation";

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
      };
    };

    systemd.user.services.voxtype = {
      Unit = {
        Description = "voxtype push-to-talk dictation daemon";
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
      bind = [ "${cfg.bindMods}, ${cfg.bindKey}, exec, ${voxtype} record start" ];
      bindr = [ "${cfg.bindMods}, ${cfg.bindKey}, exec, ${voxtype} record stop" ];
    };
  };
}
