{ config, pkgs, ... }:

{
  imports = [
    ./programs/git.nix
    ./programs/vscode.nix
    ./programs/zsh.nix
    ./modules/animated-wallpaper.nix
    ./modules/audio-simple.nix
    ./modules/battery-alert.nix
    ./modules/chat.nix
    ./modules/claude-code.nix
    ./modules/hm-auto-commit.nix
    ./modules/hms.nix
    ./modules/desktop-integration.nix
    ./modules/fzf.nix
    ./modules/gaming.nix
    ./modules/gnome.nix
    ./modules/hyprland.nix
    ./modules/kitty.nix
    ./modules/launcher.nix
    ./modules/lights.nix
    ./modules/neovim.nix
    ./modules/notifications.nix
    # ./modules/theme.nix
    ./modules/tmux.nix
    ./modules/tridactyl.nix
    ./modules/voxtype.nix
    ./modules/zen.nix
  ];

  home.username = "djh";
  home.homeDirectory = "/home/djh";
  home.stateVersion = "25.11";
  # nixpkgs (unstable) version does not match home-manager release version by
  # design. This suppresses the mismatch warning.
  home.enableNixpkgsReleaseCheck = false;

  nixpkgs.config.allowUnfree = true;

  # Module enables
  djh.animated-wallpaper.enable = true;
  djh.audio.enable = true;
  djh.battery-alert.enable = true;
  djh.chat.enable = true;
  djh.claude-code.enable = true;
  djh.hm-auto-commit.enable = true;
  djh.hms.enable = true;
  djh.launcher.enable = true;
  djh.lights.enable = true;
  djh.desktop-integration.enable = true;
  djh.fzf.enable = true;
  djh.gaming.enable = true;
  djh.gnome.enable = true;
  djh.gnome.enableTilingExtensions = true;
  djh.hyprland.enable = true;
  djh.kitty.enable = true;
  djh.neovim.enable = true;
  djh.notifications.enable = true;
  djh.tmux.enable = true;
  djh.tridactyl.enable = true;
  djh.voxtype.enable = true;
  djh.voxtype.mouseButton = "mouse:276";
  djh.voxtype.chordButton = "mouse:275";
  djh.voxtype.claude.enable = true;
  djh.zen.enable = true;

  home.packages = import ./programs/packages.nix { inherit pkgs; };

  home.sessionVariables = {
    BROWSER = "firefox";
    DEFAULT_BROWSER = "firefox";
    NIX_BUILD_SHELL = "${pkgs.bash}/bin/bash";
  };

  # Firefox as default browser
  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "text/html" = "firefox.desktop";
      "x-scheme-handler/http" = "firefox.desktop";
      "x-scheme-handler/https" = "firefox.desktop";
      "x-scheme-handler/about" = "firefox.desktop";
      "x-scheme-handler/unknown" = "firefox.desktop";
    };
  };

  programs.hyprshot.enable = true;
  programs.home-manager.enable = true;

  services.udiskie.enable = true;
}
