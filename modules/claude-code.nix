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
      # Pinned ahead of nixpkgs for Opus 5.6 support (first in 2.1.357). Drop
      # the override once nixpkgs' claude-code reaches this version.
      package = pkgs.claude-code.override {
        manifest = {
          version = "2.1.357";
          platforms.linux-x64 = {
            binary = "claude.zst";
            checksum = "c81b613497998c45b2e87dfb0416a35aefbe0656a7401a05b98d4b108032d2df";
          };
        };
      };

      # Loaded into every session (including the voice-started ones), so it
      # holds only stable facts. Procedures that get repeated belong in
      # skills or scripts, and facts learned over time in auto memory.
      context = ''
        # About this system

        - NixOS (flakes) on a Lenovo Yoga laptop with an Intel iGPU, running Hyprland on Wayland. Everything is declarative: if a change is not in the Nix config it does not persist.
        - Two repos, composed. `/etc/nixos` is the system flake. `~/.config/home-manager` is the user flake (github DanielHatakeyama/nixos-config), pulled into the system flake as an input. Read `~/.config/home-manager/NORTH_STAR.md` before structural changes.
        - `hms` applies the home-manager config. On main it also commits and pushes to GitHub (modules/hm-auto-commit.nix). `hms --session <name>` works in a worktree and does not push, and `hms land <name>` merges it.
        - Hyprland and waybar live in `modules/hyprland.nix`. Edit the Nix, not the generated `~/.config/hypr/hyprland.conf`: it is a read-only symlink into the store.
        - Keyboard: caps is escape, and Alt and Super are swapped (`altwin:swap_alt_win`), so Hyprland sees the physical Alt key as SUPER and the physical Super key as ALT.
        - Voice dictation is voxtype (`modules/voxtype.nix`). Requests may arrive dictated, so expect small speech-to-text errors.
        - Your shell is attached to the live desktop session. Never run `wtype`, `ydotool` or similar to test things: it types into whatever window the user has focused.
        - Hosting: to put a site or app on a subdomain of danielhatakeyama.com, run `~/code/danielhatakeyama.com/host NAME FOLDER|PORT|pi:PORT` (see the README there). Subdomains ask for the user's login by default. Make one public only if the user asks for that.
      '';
    };

    # Welcome-screen mascot, a Claude Code mod. Claude Code loads any plugin
    # folder it finds under ~/.claude/skills in every session.
    home.file.".claude/skills/purple-alien".source = ../plugins/purple-alien;
  };
}
