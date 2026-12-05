{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.djh.claude-code;
in
{
  options.djh.claude-code = {
    enable = mkEnableOption "Claude Code CLI";
  };

  config = mkIf cfg.enable {
    programs.claude-code = {
      enable = true;
      package = pkgs.claude-code;

      # Loaded into every session (including the voice-started ones), so it
      # holds only stable facts. Procedures that get repeated belong in
      # skills or scripts, and facts learned over time in auto memory.
      memory.text = ''
        # About this system

        - NixOS (flakes) on a Lenovo Yoga laptop with an Intel iGPU, running Hyprland on Wayland. Everything is declarative: if a change is not in the Nix config it does not persist.
        - Two repos, composed. `/etc/nixos` is the system flake. `~/.config/home-manager` is the user flake (github DanielHatakeyama/nixos-config), pulled into the system flake as an input. Read `~/.config/home-manager/NORTH_STAR.md` before structural changes.
        - `hms` applies the home-manager config. On main it also commits and pushes to GitHub (modules/hm-auto-commit.nix). `hms --session <name>` works in a worktree and does not push, and `hms land <name>` merges it.
        - Hyprland and waybar live in `modules/hyprland.nix`. Edit the Nix, not the generated `~/.config/hypr/hyprland.conf`: it is a read-only symlink into the store.
        - Keyboard: caps is escape, and Alt and Super are swapped (`altwin:swap_alt_win`), so Hyprland sees the physical Alt key as SUPER and the physical Super key as ALT.
        - Voice dictation is voxtype (`modules/voxtype.nix`). Requests may arrive dictated, so expect small speech-to-text errors.
        - Your shell is attached to the live desktop session. Never run `wtype`, `ydotool` or similar to test things: it types into whatever window the user has focused.
      '';
    };
  };
}
