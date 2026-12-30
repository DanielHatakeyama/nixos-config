{ config, lib, pkgs, ... }:

with lib;

{
  options.djh.desktop-integration = {
    enable = mkEnableOption "Desktop integration for Nix packages";

    # Allow users to specify additional packages that need desktop file fixes
    packages = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = "Additional packages to ensure desktop files for";
      example = [ pkgs.obsidian pkgs.discord ];
    };
  };

  config = mkIf config.djh.desktop-integration.enable {
    # Force desktop file updates for common problematic packages
    xdg.desktopEntries.obsidian = {
      name = "Obsidian";
      comment = "Knowledge base";
      exec = "obsidian %U";
      icon = "obsidian";
      terminal = false;
      categories = [ "Office" ];
      mimeType = [ "x-scheme-handler/obsidian" ];
    };

    # Google Meet as standalone app using Chromium
    xdg.desktopEntries.google-meet = {
      name = "Google Meet";
      comment = "Google Meet video conferencing";
      exec = "${pkgs.chromium}/bin/chromium --app=https://meet.google.com --enable-features=WebRTCPipeWireCapturer";
      icon = "google-chrome";
      terminal = false;
      categories = [ "Network" "AudioVideo" "Chat" ];
      settings = {
        StartupNotify = "true";
        StartupWMClass = "meet.google.com";
      };
    };

    # ChatGPT as a standalone app. OpenAI ships no Linux desktop app (nixpkgs'
    # chatgpt packages are macOS-only), so this is its web app in a Chromium
    # app window, like Google Meet above.
    xdg.desktopEntries.chatgpt = {
      name = "ChatGPT";
      comment = "ChatGPT web app in its own window";
      exec = "${pkgs.chromium}/bin/chromium --app=https://chatgpt.com";
      icon = "chromium";
      terminal = false;
      categories = [ "Network" "Chat" ];
      settings = {
        StartupNotify = "true";
        StartupWMClass = "chatgpt.com";
      };
    };

    # Claude Duet as a standalone app. Anthropic's only desktop build is for
    # macOS, so this is its web app in a Chromium app window, like ChatGPT above.
    xdg.desktopEntries.claude-duet = {
      name = "Claude Duet";
      comment = "Claude Duet web app in its own window";
      exec = "${pkgs.chromium}/bin/chromium --app=https://claude.ai/duet";
      icon = "chromium";
      terminal = false;
      categories = [ "Network" "Chat" ];
      settings = {
        StartupNotify = "true";
        # The app id Chromium gives an --app window: chrome-<host>__<path>-<profile>
        StartupWMClass = "chrome-claude.ai__duet-Default";
      };
    };

    # Zoom with proper audio integration
    xdg.desktopEntries.zoom = {
      name = "Zoom";
      comment = "Video conferencing with enhanced audio support";
      exec = "${pkgs.zoom-us}/bin/zoom";
      icon = "zoom";
      terminal = false;
      categories = [ "Network" "AudioVideo" "Chat" ];
      settings = {
        StartupNotify = "true";
        StartupWMClass = "zoom";
      };
    };

    # Ensure desktop database is updated
    xdg.mimeApps.enable = true;

    # Chromium: used for Google Meet and other WebRTC applications
    programs.chromium = {
      enable = true;
      package = pkgs.chromium;
      commandLineArgs = [
        "--enable-webrtc"
        "--enable-audio-input-permissions"
        "--disable-setuid-sandbox"
        "--enable-features=WebRTCPipeWireCapturer"
      ];
    };

    # Script to manually fix desktop files for any package
    home.packages = [
      (pkgs.writeShellScriptBin "nix-desktop-fix" ''
        #!/bin/bash
        
        # Script to manually create desktop files for Nix packages
        
        if [ -z "$1" ]; then
          echo "Usage: nix-desktop-fix <package-name>"
          echo "Example: nix-desktop-fix obsidian"
          exit 1
        fi
        
        PACKAGE_NAME="$1"
        PACKAGE_PATH=$(which "$PACKAGE_NAME" 2>/dev/null)
        
        if [ -z "$PACKAGE_PATH" ]; then
          echo "Error: Package '$PACKAGE_NAME' not found in PATH"
          exit 1
        fi
        
        # Get the nix store path
        NIX_PATH=$(dirname "$(dirname "$PACKAGE_PATH")")
        
        # Look for desktop files in the package
        DESKTOP_FILES=$(find "$NIX_PATH/share/applications" -name "*.desktop" 2>/dev/null)
        
        if [ -z "$DESKTOP_FILES" ]; then
          echo "No desktop files found for $PACKAGE_NAME"
          echo "Creating a basic desktop file..."
          
          mkdir -p ~/.local/share/applications
          cat > ~/.local/share/applications/"$PACKAGE_NAME".desktop << EOF
        [Desktop Entry]
        Name=$PACKAGE_NAME
        Comment=Application installed via Nix
        Exec=$PACKAGE_PATH %U
        Icon=$PACKAGE_NAME
        Type=Application
        Categories=Application;
        Terminal=false
        EOF
          echo "Created ~/.local/share/applications/$PACKAGE_NAME.desktop"
        else
          echo "Found desktop files for $PACKAGE_NAME:"
          for desktop_file in $DESKTOP_FILES; do
            filename=$(basename "$desktop_file")
            echo "Copying $filename to ~/.local/share/applications/"
            mkdir -p ~/.local/share/applications
            cp "$desktop_file" ~/.local/share/applications/
          done
        fi
        
        # Update desktop database
        update-desktop-database ~/.local/share/applications 2>/dev/null || true
        echo "Desktop database updated!"
      '')
    ];
  };
}
