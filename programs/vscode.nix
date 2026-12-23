{ config, pkgs, ... }:

{
  programs.vscode = {
    enable = true;
    profiles.default = {
      # Copilot is not listed: nixpkgs removed both extensions (upstream deprecation).
      extensions = with pkgs.vscode-extensions; [
        eamodio.gitlens
        vscodevim.vim
      ];
    };
  };
}
