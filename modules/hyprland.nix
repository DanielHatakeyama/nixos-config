args@{ config, lib, pkgs, ... }:

with lib;

let
  # The nixpkgs the cube plugin is built from: it must yield the same Hyprland as
  # the running one. Standalone (hms) passes the pinned set as a special arg. The
  # NixOS module build passes none, and there pkgs is the system's own, which is
  # exactly right. A `? pkgs` default in the header would not work: the module
  # system looks the argument up regardless and fails.
  hyprlandPkgs = args.hyprlandPkgs or pkgs;

  # Nix-managed so the bindl entries below reference a store path, not a
  # hardcoded ~/.config/home-manager/... location that breaks if this repo
  # isn't checked out at exactly that path.
  audioSwitch = pkgs.writeShellScript "audio-switch" (builtins.readFile ../scripts/audio-switch.sh);

  # The waybar animations button flips the running compositor's setting. It is
  # not persisted: a reload returns to the configured default (on).
  hyprctl = "${pkgs.hyprland}/bin/hyprctl";
  animationsOn = "${hyprctl} getoption animations:enabled | ${pkgs.gnugrep}/bin/grep -q 'int: 1'";

  animationsToggle = pkgs.writeShellScript "animations-toggle" ''
    if ${animationsOn}; then
      ${hyprctl} keyword animations:enabled 0
    else
      ${hyprctl} keyword animations:enabled 1
    fi
    ${pkgs.procps}/bin/pkill -RTMIN+9 waybar
  '';

  animationsStatus = pkgs.writeShellScript "animations-status" ''
    if ${animationsOn}; then
      echo '{"text": "󰓅", "class": "on", "tooltip": "Window animations: on"}'
    else
      echo '{"text": "󰓅", "class": "off", "tooltip": "Window animations: off"}'
    fi
  '';

  # The waybar display button switches the external monitor between extending
  # the laptop screen and mirroring it. State is read back from the compositor
  # (mirrorOf), never stored, so it cannot drift; a config reload returns to
  # extend, the declared default. The button hides when nothing is plugged in.
  jqBin = "${pkgs.jq}/bin/jq";

  displayInfo = pkgs.writeShellScript "display-info" ''
    # Prints "<external output> <mirrorOf>", or nothing without an external display.
    ${hyprctl} monitors -j | ${jqBin} -r '[.[] | select(.name != "eDP-1")][0] | select(. != null) | "\(.name) \(.mirrorOf)"'
  '';

  displayToggle = pkgs.writeShellScript "display-toggle" ''
    read -r ext mirrored < <(${displayInfo})
    [ -n "$ext" ] || exit 0
    if [ "$mirrored" = none ]; then
      ${hyprctl} keyword monitor "$ext,preferred,auto,1,mirror,eDP-1"
    else
      ${hyprctl} keyword monitor "$ext,preferred,1920x0,1"
    fi
    ${pkgs.procps}/bin/pkill -RTMIN+11 waybar
  '';

  displayStatus = pkgs.writeShellScript "display-status" ''
    read -r ext mirrored < <(${displayInfo})
    if [ -z "$ext" ]; then
      echo '{"text": "", "class": "none", "tooltip": "No external display"}'
    elif [ "$mirrored" = none ]; then
      echo "{\"text\": \"󰍹\", \"class\": \"extend\", \"tooltip\": \"$ext extends the laptop screen (click to mirror)\"}"
    else
      echo "{\"text\": \"󰍺\", \"class\": \"mirror\", \"tooltip\": \"$ext mirrors the laptop screen (click to extend)\"}"
    fi
  '';

  # Double left click while holding the mouse window control button toggles
  # fullscreen, like Super+F. Hyprland has no double-click bind, so each click
  # runs this: a second press within 400ms and a few pixels of the first counts.
  # The distance check keeps two quick drags (grab, let go, grab again) from
  # toggling fullscreen by accident. MOUSEWM_DRY=1 only reports the decision.
  mousewmClick = pkgs.writeShellScript "mousewm-click" ''
    state="''${XDG_RUNTIME_DIR:-/tmp}/mousewm-click"
    now=$(${pkgs.coreutils}/bin/date +%s%3N)
    pos=$(${hyprctl} cursorpos)
    x=''${pos%%,*}
    y=''${pos##*, }
    if [ -r "$state" ] && read -r t px py < "$state"; then
      dt=$((now - t))
      dx=$((x - px)); dx=''${dx#-}
      dy=$((y - py)); dy=''${dy#-}
      if [ "$dt" -le 400 ] && [ $((dx + dy)) -le 8 ]; then
        rm -f "$state"
        if [ -n "''${MOUSEWM_DRY:-}" ]; then echo "double click"; else ${hyprctl} dispatch fullscreen 0; fi
        exit 0
      fi
    fi
    echo "$now $x $y" > "$state"
    [ -z "''${MOUSEWM_DRY:-}" ] || echo "first click"
  '';

  # Waybar click popups: small floating windows that slide down from the bar,
  # right-aligned under it, instead of a tiled terminal. Clicking the item again
  # closes the popup. `class` is a regex shared by the window rule and the
  # open/closed check; w and h are in pixels.
  # wifitui: the theme's own palette in place of its default amber, and line
  # icons from the Nerd Font instead of emoji. Signal strength runs from cyan
  # (strong) to crimson (weak). Pairs are [light terminal, dark terminal].
  wifiTheme = pkgs.writeText "wifitui-theme.toml" ''
    Primary = ["#ff5f7e", "#ff5f7e"]
    Subtle = ["#8f89a8", "#9c97b4"]
    Success = ["#5fd6a0", "#7be0a8"]
    Error = ["#ff7a6a", "#ff8a7a"]
    Normal = ["#f1eefa", "#f1eefa"]
    Disabled = ["#5b5675", "#5b5675"]
    Border = ["#3f8fb5", "#3f8fb5"]
    SignalHigh = ["#4ed0f9", "#4ed0f9"]
    SignalLow = ["#de1f3d", "#de1f3d"]
    Saved = ["#6aa8ff", "#6aa8ff"]
    TitleIcon = "󰖩 "
    NetworkSecureIcon = "󰌾 "
    NetworkOpenIcon = "󰌿 "
    NetworkUnknownIcon = "󰘥 "
    NetworkSavedIcon = "󰆓 "
    AccessPointIcon = "󰀃"
  '';

  # bluetui takes its colours from the terminal, so it already matches. Esc
  # closes it like the other popups (it only quits on q otherwise).
  bluetuiConfig = pkgs.writeText "bluetui-config.toml" ''
    esc_quit = true
  '';

  # nmtui draws with its own bright blue palette. This keeps it on the terminal's
  # own (translucent) background with cyan edges and a crimson selection.
  newtColors = concatStringsSep ";" [
    "root=white,default"
    "window=white,default"
    "border=cyan,default"
    "title=white,default"
    "button=black,cyan"
    "actbutton=white,red"
    "compactbutton=white,default"
    "checkbox=white,default"
    "actcheckbox=white,red"
    "entry=white,default"
    "disentry=gray,default"
    "label=white,default"
    "listbox=white,default"
    "actlistbox=white,red"
    "sellistbox=white,red"
    "actsellistbox=white,red"
    "textbox=white,default"
    "acttextbox=white,red"
    "helpline=gray,default"
    "roottext=white,default"
    "emptyscale=,gray"
    "fullscale=,cyan"
    "shadow=,default"
  ];

  kitty = "${pkgs.kitty}/bin/kitty";
  popupKitty = class: size: "${kitty} --class ${class} -o confirm_os_window_close=0 -o window_padding_width=14 -o font_size=${size}";
  popups = {
    btop = {
      class = "popup-btop";
      w = 900;
      h = 580;
      launch = "${popupKitty "popup-btop" "11"} ${config.programs.btop.package}/bin/btop";
    };
    mixer = {
      class = "popup-mixer";
      w = 720;
      h = 460;
      launch = "${popupKitty "popup-mixer" "12"} ${pkgs.pulsemixer}/bin/pulsemixer";
    };
    wifi = {
      class = "popup-wifi";
      w = 780;
      h = 520;
      launch = "${popupKitty "popup-wifi" "12"} ${pkgs.wifitui}/bin/wifitui --theme=${wifiTheme}";
    };
    network = {
      class = "popup-network";
      w = 780;
      h = 520;
      launch = "${popupKitty "popup-network" "12"} env NEWT_COLORS='${newtColors}' ${pkgs.networkmanager}/bin/nmtui";
    };
    disk = {
      class = "popup-disk";
      w = 900;
      h = 580;
      # -x: only this filesystem (skips /proc and friends); -q: calmer redraws while it scans.
      launch = "${popupKitty "popup-disk" "11"} ${pkgs.ncdu}/bin/ncdu -x -q --color dark /";
    };
    bluetui = {
      class = "popup-bluetui";
      w = 720;
      h = 480;
      # bluetui paints with the terminal's own colours; these three give its green, yellow and blue
      # the theme's cyan, rose and soft blue (normal and bright).
      launch = "${popupKitty "popup-bluetui" "12"} -o color2=#4ed0f9 -o color10=#4ed0f9 -o color3=#ff8fa6 -o color11=#ff8fa6 -o color4=#aab4ff -o color12=#aab4ff ${pkgs.bluetui}/bin/bluetui -c ${bluetuiConfig}";
    };
    bluetooth = {
      class = "([.]blueman-manager-wrapped|blueman-manager)";
      w = 520;
      h = 460;
      launch = "blueman-manager";
    };
  };

  popupToggle = name: p: pkgs.writeShellScript "popup-${name}" ''
    if ${hyprctl} -j clients | ${pkgs.jq}/bin/jq -e 'any(.[]; .class | test("^${p.class}$"))' > /dev/null; then
      ${hyprctl} dispatch closewindow 'class:^${p.class}$'
    else
      exec ${p.launch}
    fi
  '';
  popup = mapAttrs popupToggle popups;

  # Later rules beat the generic "centre every floating window" rule below.
  popupRules = concatLists (mapAttrsToList
    (_: p:
      let m = "match:class ^${p.class}$"; in [
        "float on, ${m}"
        "size ${toString p.w} ${toString p.h}, ${m}"
        "move monitor_w-${toString (p.w + 8)} 44, ${m}"
        "rounding 14, ${m}"
        "animation slide top, ${m}"
      ])
    popups);

  # Windows-style snip: drag a region and it is saved, copied to the clipboard
  # and announced. Esc cancels quietly. The overlay is dimmed with a cyan outline
  # to match the theme. Saving and copying never wait on anything else.
  screenshotDir = "${config.home.homeDirectory}/Pictures/Screenshots";
  claude = "${config.home.profileDirectory}/bin/claude";

  screenshotClip = pkgs.writeShellScript "screenshot-clip" ''
    region=$(${pkgs.slurp}/bin/slurp -b '#0a0c1a66' -c '#4ed0f9ff' -s '#ffffff12' -w 2) || exit 0
    mkdir -p ${screenshotDir}
    file="${screenshotDir}/$(date +%Y-%m-%d_%H-%M-%S).png"
    ${pkgs.grim}/bin/grim -g "$region" "$file"
    ${pkgs.wl-clipboard}/bin/wl-copy --type image/png < "$file"
    ${pkgs.libnotify}/bin/notify-send -a Screenshot -t 2500 \
      -h string:x-dunst-stack-tag:screenshot "Screenshot copied" "Saved in Pictures/Screenshots"
    ${optionalString config.djh.hyprland.screenshots.aiNaming ''
    # Named in the background so the snip itself is instant.
    ${pkgs.util-linux}/bin/setsid -f ${screenshotName} "$file" > /dev/null 2>&1
    ''}
  '';

  # Asks a small, fast Claude model what the screenshot shows, renames the file
  # to "<timestamp>-<short-description>.png" and records a sentence about it in
  # index.tsv (searched by `shots`). Any failure leaves the timestamped file as
  # it is. NOTE: this sends the image to Anthropic; set
  # djh.hyprland.screenshots.aiNaming = false to keep screenshots fully local.
  screenshotName = pkgs.writeShellScript "screenshot-name" ''
    file="$1"
    [ -f "$file" ] || exit 0
    cd "$(dirname "$file")"
    base=$(basename "$file" .png)
    # The prompt goes in on stdin: --tools takes several values and would swallow
    # a prompt placed after it.
    out=$(printf '%s' "Read the image file $base.png in the current directory. Reply with exactly two lines and nothing else. Line 1: a filename slug of 3 to 6 lowercase words joined by dashes saying what the screenshot shows. Line 2: one plain sentence describing it, including any visible app, website, error message or key text." \
      | timeout 90 ${claude} -p --model haiku --no-session-persistence --tools Read 2> /dev/null) || exit 0
    slug=$(printf '%s\n' "$out" | head -n 1 | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' '-' | tr -s '-' | sed 's/^-//; s/-$//' | cut -c1-60)
    desc=$(printf '%s\n' "$out" | sed -n 2p | tr '\t\n' '  ')
    [ -n "$slug" ] || exit 0
    new="$base-$slug.png"
    [ -e "$new" ] && exit 0
    mv -n "$base.png" "$new"
    printf '%s\t%s\n' "$new" "$desc" >> index.tsv
  '';

  # shots [words]: search the screenshot descriptions (all words must match),
  # newest first. With no words, lists the latest 20.
  shots = pkgs.writeShellScriptBin "shots" ''
    idx="${screenshotDir}/index.tsv"
    [ -f "$idx" ] || { echo "No screenshots have been described yet." >&2; exit 1; }
    results=$(${pkgs.coreutils}/bin/tac "$idx")
    for word in "$@"; do
      results=$(printf '%s\n' "$results" | ${pkgs.gnugrep}/bin/grep -iF -- "$word" || true)
    done
    printf '%s\n' "$results" | ${pkgs.coreutils}/bin/head -n 20 \
      | ${pkgs.gawk}/bin/awk -F'\t' 'NF { printf "%s\n    %s\n", $1, $2 }'
  '';

  # The workspace slide used whenever the cube transition is off. The cube plugin
  # restores exactly this line when toggled off, so the two cannot drift apart.
  workspaceSlide = "workspaces, 1, 2.5, snap, slide";

  # Independent of the animations button: the cube draws its own transition, so
  # it works with regular animations on or off. State lives in the plugin and is
  # mirrored to a file in the runtime dir for the status script.
  cubeState = "\${XDG_RUNTIME_DIR:-/tmp}/hyprcube-state";

  cubeToggle = pkgs.writeShellScript "cube-toggle" ''
    ${hyprctl} dispatch hyprcube:toggle
    # The loaded plugin may be older than this config (it is only swapped at
    # login), so restore the slide from here rather than trusting its copy.
    if [ "$(cat "${cubeState}" 2>/dev/null)" = off ]; then
      ${hyprctl} keyword animation "${workspaceSlide}"
    fi
    ${pkgs.procps}/bin/pkill -RTMIN+10 waybar
  '';

  cubeStatus = pkgs.writeShellScript "cube-status" ''
    if [ "$(cat "${cubeState}" 2>/dev/null)" = on ]; then
      echo '{"text": "󰆧", "class": "on", "tooltip": "Cube transition: on"}'
    else
      echo '{"text": "󰆧", "class": "off", "tooltip": "Cube transition: off"}'
    fi
  '';
in
{
  options.djh.hyprland = {
    enable = mkEnableOption "Hyprland wayland compositor configuration";

    enableTiling = mkOption {
      type = types.bool;
      default = true;
      description = "Enable automatic tiling behavior";
    };

    gaps = mkOption {
      type = types.int;
      default = 6;
      description = "Window gaps in pixels (matching yabai config)";
    };

    borderSize = mkOption {
      type = types.int;
      default = 2;
      description = "Window border size in pixels";
    };

    workspaceLabels = mkOption {
      type = types.listOf types.str;
      default = [ "code" "browser" "terminal" "chat" "code2" "daemon" "notes" "chat1" "chat2" ];
      description = "Labels for workspaces (corresponds to yabai space labels)";
    };

    terminal = mkOption {
      type = types.str;
      default = "kitty";
      description = "Default terminal emulator";
    };

    extraConfig = mkOption {
      type = types.lines;
      default = "";
      description = "Additional Hyprland configuration";
    };

    screenshots.aiNaming = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Name each snip (Windows key + Shift + S) with a short description and add
        it to a searchable index, by asking a Claude model what the image shows.
        This sends every snip to Anthropic; turn it off to keep them fully local.
        The snip is saved and copied either way.
      '';
    };

    cube = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          PowerPoint-style 3D cube transition between workspaces (plugins/hyprcube),
          with the stone-sliding meme sound. Replaces the built-in workspace slide.
        '';
      };

      durationMs = mkOption {
        type = types.ints.positive;
        default = 1400;
        description = "Length of the cube rotation in milliseconds";
      };

      depth = mkOption {
        type = types.float;
        default = 1.6;
        description = "Camera distance in cube widths. Smaller is a stronger perspective.";
      };
    };
  };

  config = mkIf config.djh.hyprland.enable {
    # TUI system monitor (opened from the waybar cpu/memory modules). The
    # config is a read-only store symlink, so in-app option changes don't persist.
    programs.btop = {
      enable = true;
      settings = {
        color_theme = "tokyo-night";
        vim_keys = true;
        save_config_on_exit = false;
      };
    };
    # Replace the btop.conf that btop wrote itself.
    xdg.configFile."btop/btop.conf".force = true;

    # Install Hyprland and related packages
    home.packages = with pkgs; [
      hyprpaper # Wallpaper daemon
      hypridle # Idle daemon
      hyprlock # Screen locker
      hyprpicker # Color picker
      wl-clipboard # Wayland clipboard utilities
      grim # Screenshot tool
      slurp # Area selection for screenshots
      swappy # Screenshot editor
      waybar # Status bar
      dunst # Notification daemon
      pulsemixer # TUI volume control with vim keybinds
      blueman # Bluetooth manager GUI
      brightnessctl # Brightness control
      playerctl # Media control
      wlogout # Logout menu
      wtype # Wayland typing tool for key injection
      jq # JSON processor for Hyprland commands
      # Client CLI only (pactl) — PipeWire's own pulse socket
      # (services.pipewire.pulse.enable, system-level) provides the server
      # side, but nothing installs the client binary scripts/audio-switch.sh
      # calls. Without this, SUPER+F1/F2/F3 silently no-op.
      pulseaudio
      # Cursor themes
      vanilla-dmz
      adwaita-icon-theme
      capitaine-cursors
      # Fonts
      jetbrains-mono
      nerd-fonts.jetbrains-mono
      nerd-fonts.symbols-only
      inter
      # Disk usage browser (opened from the disk item in the bar)
      ncdu
      shots # search screenshot descriptions
    ];

    # Declaratively set the cursor theme.
    home.pointerCursor = {
      enable = true;
      package = pkgs.capitaine-cursors;
      name = "capitaine-cursors";
      size = 24;
      gtk.enable = true;
      # x11.enable omitted: cursor is configured for XWayland via the
      # XCURSOR_THEME/XCURSOR_SIZE env vars in the Hyprland env block below.
    };

    # GTK 4 no longer inherits gtk.theme by default. This keeps the old behaviour,
    # so GTK 4 apps keep the same theme as GTK 3 ones (adw-gtk3-dark, set in gnome.nix).
    gtk.gtk4.theme = config.gtk.theme;

    # Ensure GTK also uses the correct cursor theme
    gtk = {
      enable = true;
      cursorTheme = {
        package = pkgs.capitaine-cursors;
        name = "capitaine-cursors";
        size = 24;
      };
    };

    # Enable Hyprland
    wayland.windowManager.hyprland = {
      enable = true;
      package = pkgs.hyprland;
      systemd.enable = true;
      xwayland.enable = true;
      plugins = optional config.djh.hyprland.cube.enable (hyprlandPkgs.callPackage ../plugins/hyprcube/default.nix {
        inherit (config.djh.hyprland.cube) durationMs depth;
        fallbackAnimation = workspaceSlide;
      });
      # Pinned explicitly rather than relying on home-manager's
      # stateVersion-gated default (which silently switches to "lua" once
      # home.stateVersion reaches 26.05) — this whole config is hyprlang
      # syntax, so staying on it should be a deliberate, visible choice.
      configType = "hyprlang";

      settings = {
        # Monitor configuration - explicit for both displays
        monitor = [
          "eDP-1,1920x1200@60,0x0,1.0" # Laptop display at 0x0
          "HDMI-A-1,preferred,1920x0,1.0" # External display - auto-negotiate mode
          # (was hardcoded to 3840x2160@30 for a 4K TV, but the actual monitor
          # plugged into HDMI-A-1 day-to-day is a 1080p Samsung C27F390 that
          # doesn't support that mode, causing a black screen until manually
          # overridden with `hyprctl keyword monitor HDMI-A-1,1920x1080@60,...`)
        ];

        # Ensure apps run natively on Wayland (Electron, Qt, GTK, etc.)
        # These env vars are applied to Hyprland and all child processes.
        env = [
          "XDG_CURRENT_DESKTOP,Hyprland"
          "XDG_SESSION_TYPE,wayland"
          "ELECTRON_OZONE_PLATFORM_HINT,auto"
          "NIXOS_OZONE_WL,1"
          "OZONE_PLATFORM_HINT,auto"
          "GTK_USE_PORTAL,1"
          "QT_QPA_PLATFORM,wayland;xcb"
          "MOZ_ENABLE_WAYLAND,1"
          "QT_WAYLAND_DISABLE_WINDOWDECORATION,1"
          "SDL_VIDEODRIVER,wayland"
          "XCURSOR_THEME,capitaine-cursors"
          "XCURSOR_SIZE,24"
        ];

        # Input configuration - your keyboard mapping
        input = {
          kb_layout = "us";
          kb_options = "caps:escape,altwin:swap_alt_win"; # Caps→Escape, Alt↔Super

          follow_mouse = 1;
          sensitivity = 0; # -1.0 - 1.0, 0 means no modification

          touchpad = {
            natural_scroll = true;
            disable_while_typing = false;
            tap-to-click = true;
          };
        };

        # General configuration
        general = {
          gaps_in = 4;
          gaps_out = 8;
          border_size = 2;
          "col.active_border" = "rgba(89b4faff) rgba(cba6f7ff) 45deg"; # Clean blue to purple gradient
          "col.inactive_border" = "rgba(313244ff)"; # Subtle gray
          layout = "dwindle"; # BSP-like layout
          allow_tearing = false;
        };

        # Decoration settings
        decoration = {
          rounding = 12;

          blur = {
            enabled = true;
            size = 6;
            passes = 2;
            new_optimizations = true;
          };
        };

        # Miscellaneous behavior tweaks
        misc = {
          disable_hyprland_logo = true; # no splash/logo
          disable_splash_rendering = true;
          focus_on_activate = true;
          # Closest current replacement for the removed fullscreen focus behavior
          on_focus_under_fullscreen = 1;
          initial_workspace_tracking = 1;
        };

        # Disable on-screen debug/error overlay at the top-left
        debug = {
          overlay = false;
        };

        # Firefox 144 crashes on startup when Hyprland advertises the
        # wp_color_manager_v1 protocol: Firefox mis-negotiates the protocol
        # version and hits "wp_image_description_v1 has no event 2"
        # (Mozilla bug 2007856, fixed upstream in Firefox but not yet in
        # this nixpkgs build). Disabling Hyprland's color management
        # pipeline stops it from advertising that protocol at all, which
        # works around the crash until either side ships a fix.
        # Remove this once Firefox or Hyprland picks up the fix.
        render = {
          cm_enabled = false;
        };

        # Animation configuration
        # Short ease-out curves keep movement feeling instant while still
        # easing into place; "pop" overshoots slightly for new windows.
        animations = {
          enabled = true;
          bezier = [
            "snap, 0.16, 1, 0.3, 1"
            "pop, 0.2, 1.15, 0.3, 1"
          ];
          animation = [
            "windowsIn, 1, 2.2, pop, popin 80%"
            "windowsOut, 1, 1.6, snap, popin 85%"
            "windowsMove, 1, 2.2, snap"
            "fadeIn, 1, 2, snap"
            "fadeOut, 1, 1.5, snap"
            "fadeSwitch, 1, 2, snap"
            "border, 1, 3, snap"
            # Always the slide. The cube plugin switches it off itself once it
            # has loaded (and again after every config reload), so a plugin
            # that is missing or fails to load leaves the normal transition
            # instead of no workspace animation at all.
            workspaceSlide
            "layers, 1, 2, snap, fade"
            # A layer fade that is not set falls back to the global 800ms, which left
            # the bar lingering after Super+F. Out is off (the bar just goes), in is quick.
            "fadeLayersOut, 0"
            "fadeLayersIn, 1, 1, snap"
          ];
        };

        # Layout configuration (dwindle = BSP-like)
        dwindle = {
          preserve_split = true;
          smart_split = false;
          smart_resizing = false;
        };

        # Frosts the wallpaper behind the translucent waybar islands. The gaps
        # between them stay clear (ignore_alpha).
        layerrule = [
          "blur on, match:namespace waybar"
          "ignore_alpha 0.2, match:namespace waybar"
          "blur on, match:namespace notifications"
          "ignore_alpha 0.3, match:namespace notifications"
        ];

        # Window rules for application-specific behavior
        windowrule = [
          # Float certain applications
          "float on, match:class ^(pavucontrol)$"
          "float on, match:class ^(rofi)$"
          "float on, match:class ^(wlogout)$"

          # VM configuration - always on workspace 10
          "workspace 10, match:class ^(gnome-boxes)$"
          "workspace 10, match:class ^\\.gnome-boxes-wrapped$"
          "workspace 10, match:title ^(.*QEMU.*Windows.*)$"

          # Default floating window size and center position
          "size 800 600, match:float true"
          "center on, match:float true"
        ] ++ popupRules;

        bind = [
          # Back side button: hold for mouse window control (see mousewm submap)
          ", mouse:275, submap, mousewm"

          # Window focus (matching skhd cmd+hjkl -> Super+hjkl after key swap)
          "SUPER, h, movefocus, l"
          "SUPER, j, movefocus, d"
          "SUPER, k, movefocus, u"
          "SUPER, l, movefocus, r"

          # Window movement
          "SUPER_SHIFT, h, movewindow, l"
          "SUPER_SHIFT, j, movewindow, d"
          "SUPER_SHIFT, k, movewindow, u"
          "SUPER_SHIFT, l, movewindow, r"

          # Workspace switching (matching skhd cmd+1-9)
          "SUPER, 1, workspace, 1"
          "SUPER, 2, workspace, 2"
          "SUPER, 3, workspace, 3"
          "SUPER, 4, workspace, 4"
          "SUPER, 5, workspace, 5"
          "SUPER, 6, workspace, 6"
          "SUPER, 7, workspace, 7"
          "SUPER, 8, workspace, 8"
          "SUPER, 9, workspace, 9"
          "SUPER, 0, workspace, 10" # Workspace 10 for VM

          # Move window to workspace (matching skhd cmd+shift+1-9)
          "SUPER_SHIFT, 1, movetoworkspace, 1"
          "SUPER_SHIFT, 2, movetoworkspace, 2"
          "SUPER_SHIFT, 3, movetoworkspace, 3"
          "SUPER_SHIFT, 4, movetoworkspace, 4"
          "SUPER_SHIFT, 5, movetoworkspace, 5"
          "SUPER_SHIFT, 6, movetoworkspace, 6"
          "SUPER_SHIFT, 7, movetoworkspace, 7"
          "SUPER_SHIFT, 8, movetoworkspace, 8"
          "SUPER_SHIFT, 9, movetoworkspace, 9"
          "SUPER_SHIFT, 0, movetoworkspace, 10" # Move to workspace 10

          # Workspace navigation (matching skhd cmd+ctrl+h/l)
          "SUPER_CTRL, h, workspace, e-1"
          "SUPER_CTRL, l, workspace, e+1"

          # VM toggle - Multiple keybinds for different contexts
          # Super+Equal: Works when outside VM (Hyprland intercepts before Windows)
          "SUPER, equal, exec, ${pkgs.writeShellScript "vm-toggle" ''
            # Get current workspace
            current=$(${pkgs.hyprland}/bin/hyprctl activeworkspace -j | ${pkgs.jq}/bin/jq -r '.id')
            
            # State file to remember the last non-VM workspace
            state_file="/tmp/hypr-vm-toggle-last-workspace"
            
            if [ "$current" = "10" ]; then
              # We're on VM workspace, go back to saved workspace
              if [ -f "$state_file" ]; then
                last_ws=$(cat "$state_file")
                ${pkgs.hyprland}/bin/hyprctl dispatch workspace "$last_ws"
              else
                # No saved workspace, default to workspace 1
                ${pkgs.hyprland}/bin/hyprctl dispatch workspace 1
              fi
            else
              # We're not on VM workspace, save current and go to VM
              echo "$current" > "$state_file"
              ${pkgs.hyprland}/bin/hyprctl dispatch workspace 10
            fi
          ''}"

          # Ctrl+Alt+Equal: Leverages VM's grab-release key (Ctrl+Alt) + workspace toggle
          # Pressing all three keys releases VM grab and triggers workspace switch
          "CTRL_ALT, equal, exec, ${pkgs.writeShellScript "vm-toggle-global" ''
            # Get active window to check if it's the VM
            active_class=$(${pkgs.hyprland}/bin/hyprctl activewindow -j | ${pkgs.jq}/bin/jq -r '.class')
            current=$(${pkgs.hyprland}/bin/hyprctl activeworkspace -j | ${pkgs.jq}/bin/jq -r '.id')
            state_file="/tmp/hypr-vm-toggle-last-workspace"
            
            # Check if we're focused on the VM window
            if [[ "$active_class" == *"virt-manager"* ]] || [[ "$active_class" == *"gnome-boxes"* ]] || [[ "$active_class" == *"qemu"* ]]; then
              # We're IN the VM, toggle out
              if [ -f "$state_file" ]; then
                last_ws=$(cat "$state_file")
                ${pkgs.hyprland}/bin/hyprctl dispatch workspace "$last_ws"
              else
                ${pkgs.hyprland}/bin/hyprctl dispatch workspace 1
              fi
            elif [ "$current" = "10" ]; then
              # We're on workspace 10 but not focused on VM, go back
              if [ -f "$state_file" ]; then
                last_ws=$(cat "$state_file")
                ${pkgs.hyprland}/bin/hyprctl dispatch workspace "$last_ws"
              else
                ${pkgs.hyprland}/bin/hyprctl dispatch workspace 1
              fi
            else
              # We're not on VM workspace, save current and go to VM
              echo "$current" > "$state_file"
              ${pkgs.hyprland}/bin/hyprctl dispatch workspace 10
            fi
          ''}"

          # Window management (matching skhd)
          "SUPER_SHIFT, q, killactive" # Close window
          "SUPER, f, fullscreen, 0" # Fullscreen toggle
          "SUPER, m, fullscreen, 1" # Maximize toggle

          # Float toggle - creates a centered floating window
          "SUPER, t, togglefloating"

          # Terminal launcher
          "SUPER, Return, exec, ${config.djh.hyprland.terminal}"

          # Application launcher (Spotlight-like)
          "SUPER, space, exec, rofi -show drun"

          # Recent workspace (matching skhd alt+tab)
          "SUPER, Tab, cyclenext,"
          "SUPER, Tab, bringactivetotop,"
          "SUPER_SHIFT, Tab, cyclenext, prev"
          "SUPER_SHIFT, Tab, bringactivetotop,"
          "ALT, Tab, workspace, previous"

          # Monitor focus switching
          "SUPER, period, focusmonitor, +1" # Focus next monitor (Super + .)
          "SUPER, comma, focusmonitor, -1" # Focus previous monitor (Super + ,)
          "SUPER_SHIFT, period, movewindow, mon:+1" # Move window to next monitor
          "SUPER_SHIFT, comma, movewindow, mon:-1" # Move window to previous monitor

          # Simple resize bindings (Super + uiop)
          "SUPER, u, resizeactive, -50 0" # Shrink width (left)
          "SUPER, p, resizeactive, 50 0" # Expand width (right) 
          "SUPER, o, resizeactive, 0 -50" # Shrink height (up)
          "SUPER, i, resizeactive, 0 50" # Expand height (down)

          # Direct resize bindings (Super + Shift + arrow keys)
          "SUPER_SHIFT, Left, resizeactive, -50 0"
          "SUPER_SHIFT, Right, resizeactive, 50 0"
          "SUPER_SHIFT, Up, resizeactive, 0 -50"
          "SUPER_SHIFT, Down, resizeactive, 0 50"

          # Browser launcher (default Firefox)
          "SUPER, b, exec, firefox"

          # Zen browser specific keybindings - tab navigation
          "CTRL, j, exec, ${pkgs.writeShellScript "zen-ctrl-j" ''
            if hyprctl activewindow -j | ${pkgs.jq}/bin/jq -r '.class' | grep -q '^zen$'; then
              ${pkgs.wtype}/bin/wtype -M ctrl -P Tab -m ctrl
            fi
          ''}"
          "CTRL, k, exec, ${pkgs.writeShellScript "zen-ctrl-k" ''
            if hyprctl activewindow -j | ${pkgs.jq}/bin/jq -r '.class' | grep -q '^zen$'; then
              ${pkgs.wtype}/bin/wtype -M ctrl -M shift -P Tab -m shift -m ctrl
            fi
          ''}"

          # Screenshot
          "SUPER, Print, exec, grim -g \"$(slurp)\" - | swappy -f -"

          # Physical Windows key + Shift + S: snip a region to the clipboard
          "ALT_SHIFT, S, exec, ${screenshotClip}"

          # System controls
          "SUPER, Delete, exec, wlogout"

          # Toggle waybar visibility
          "SUPER_SHIFT, f, exec, pkill -SIGUSR1 waybar"
        ];

        # Mouse bindings
        bindm = [
          "SUPER, mouse:272, movewindow"
          "SUPER, mouse:273, resizewindow"
          "ALT, mouse:272, resizewindow"
        ];

        # Media keys
        bindl = [
          ", XF86AudioMute, exec, wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
          ", XF86AudioPlay, exec, playerctl play-pause"
          ", XF86AudioNext, exec, playerctl next"
          ", XF86AudioPrev, exec, playerctl previous"

          # Simple audio output switching. Nix-store path, not the
          # ~/.config/home-manager/scripts/... path this used to hardcode —
          # that broke if the repo wasn't checked out at exactly that
          # location; this works regardless.
          "SUPER, F1, exec, ${audioSwitch} speakers"
          "SUPER, F2, exec, ${audioSwitch} monitor"
          "SUPER, F3, exec, ${audioSwitch} toggle"
        ];

        bindel = [
          ", XF86AudioRaiseVolume, exec, wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+"
          ", XF86AudioLowerVolume, exec, wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"
          ", XF86MonBrightnessUp, exec, brightnessctl -e4 -n1 s 5%+"
          ", XF86MonBrightnessDown, exec, brightnessctl -e4 -n1 s 5%-"
        ];

        # Startup applications. waybar and dunst are deliberately NOT here:
        # both run as proper systemd --user services (programs.waybar.systemd
        # below; services.dunst always creates one) tied to
        # graphical-session.target, which Hyprland's own systemd.enable
        # activates. That gets them Restart=on-failure and an automatic
        # reload on config changes — a bare exec-once process has neither,
        # so a crash (or anything that kills it) leaves it dead until the
        # whole session restarts, which is exactly what happened here.
        exec-once = [
          # Force set cursor theme to capitaine-cursors
          "hyprctl setcursor capitaine-cursors 24"
          "${config.djh.hyprland.terminal}"
        ];
      };

      # Additional configuration from user
      extraConfig = ''
        # Hold the back side button for window control with the mouse alone.
        # Hyprland cannot use a mouse button as a modifier, so the button
        # enters a submap and its release leaves it. This must be a hold and
        # never stick, so the release bind drops every condition that would
        # make Hyprland skip it: i = any modifiers held, l = session locked,
        # p = a window (VM, remote desktop) is inhibiting shortcuts, u = any
        # submap. Escape is the way out if the release event itself is lost.
        bindrilpu = , mouse:275, submap, reset
        submap = mousewm
        bindm = , mouse:272, movewindow
        bind = , mouse:272, exec, ${mousewmClick}
        bindm = , mouse:273, resizewindow
        bind = , mouse:274, killactive
        bind = , mouse_down, workspace, e-1
        bind = , mouse_up, workspace, e+1
        bindilp = , escape, submap, reset
        submap = reset

        ${config.djh.hyprland.extraConfig}
      '';
    };

    # Hyprpaper configuration - set wallpapers for all monitors
    services.hyprpaper = {
      enable = true;

      # hyprpaper >= 0.8 takes `wallpaper { }` blocks; the old `preload` and
      # "monitor,path" lines no longer work. An empty monitor matches every output.
      settings = {
        splash = false;

        wallpaper = [
          {
            monitor = "";
            path = "${../wallpapers/landscape.png}";
            fit_mode = "cover";
          }
        ];
      };
    };

    # Systemd service overrides for hyprpaper to ensure proper startup order
    systemd.user.services.hyprpaper = {
      Unit = {
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
    };

    # Safety net for the mousewm submap. The back side button enters it and
    # its release leaves it, but Hyprland can lose that release (it never
    # reaches the bind), which strands the session in mouse mode. This reads
    # the button state from the kernel's input events instead, so it sees every
    # release whatever Hyprland did with it, and leaves the submap if it is
    # still active. Reading events does not grab the device.
    systemd.user.services.mousewm-release = {
      Unit = {
        Description = "Leave the mousewm submap when the side button is released";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        # grep drops the flood of motion events before they reach the shell.
        ExecStart = pkgs.writeShellScript "mousewm-release" ''
          ${pkgs.coreutils}/bin/stdbuf -oL ${pkgs.libinput}/bin/libinput debug-events |
            ${pkgs.gnugrep}/bin/grep --line-buffered 'BTN_SIDE.*released' |
            while read -r _; do
              # The instance can change if the compositor restarts.
              sig=$(${pkgs.coreutils}/bin/ls -t "$XDG_RUNTIME_DIR/hypr" | ${pkgs.coreutils}/bin/head -n 1)
              export HYPRLAND_INSTANCE_SIGNATURE="$sig"
              if [ "$(${hyprctl} submap)" = mousewm ]; then
                ${hyprctl} dispatch submap reset
              fi
            done
        '';
        # "always": the pipeline ends successfully even if libinput dies.
        Restart = "always";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # Configure supporting applications
    programs.waybar = {
      enable = true;
      # Proper systemd supervision instead of a bare exec-once process (see
      # the comment on exec-once above) — Restart=on-failure, and config
      # changes trigger a reload automatically instead of needing a session
      # restart to pick up.
      systemd.enable = true;
      settings = {
        mainBar = {
          layer = "top";
          position = "top";
          height = 30;
          margin-top = 4;
          margin-left = 8;
          margin-right = 8;
          modules-left = [ "hyprland/workspaces" "hyprland/window" ];
          modules-center = [ "clock" ];
          modules-right = [ "hyprland/submap" ] ++ optional config.djh.voxtype.enable "custom/voice" ++ optional config.djh.animated-wallpaper.enable "custom/wallpaper" ++ optional config.djh.hyprland.cube.enable "custom/cube" ++ [ "custom/display" "custom/animations" "cpu" "memory" "disk" "bluetooth" "pulseaudio" "network" "battery" "tray" ];

          "hyprland/workspaces" = {
            format = "{name}";
            on-click = "activate";
            sort-by-number = true;
          };

          # Shows only while a submap is active. Click it (or Esc) to leave.
          "hyprland/submap" = {
            format = "󰆾"; # mouse window control
            on-click = "${hyprctl} dispatch submap reset";
            tooltip = false;
          };

          "hyprland/window" = {
            format = "{title}";
            max-length = 50;
          };

          clock = {
            format = "{:%a %b %d   ·   %H:%M}";
            tooltip-format = "<tt>{calendar}</tt>";
            calendar = {
              mode = "month";
              format = {
                months = "<span color='#ffffff'><b>{}</b></span>";
                weekdays = "<span color='#4ed0f9'>{}</span>";
                days = "<span color='#d9d4e8'>{}</span>";
                today = "<span color='#ff6f8a'><b><u>{}</u></b></span>";
              };
            };
          };

          "custom/display" = {
            exec = "${displayStatus}";
            return-type = "json";
            interval = 3; # also catches hotplug, which sends no signal
            signal = 11;
            on-click = "${displayToggle}";
          };

          "custom/animations" = {
            exec = "${animationsStatus}";
            return-type = "json";
            interval = "once";
            signal = 9;
            on-click = "${animationsToggle}";
          };

          "custom/cube" = {
            exec = "${cubeStatus}";
            return-type = "json";
            interval = 2; # the plugin loads after waybar starts, so poll as well as taking the signal
            signal = 10;
            on-click = "${cubeToggle}";
          };

          cpu = {
            format = " {usage}%";
            interval = 2;
            tooltip-format = "CPU {usage}%\n{avg_frequency} GHz average\nLoad {load}";
            on-click = "${popup.btop}";
          };

          # Free space on the root disk. The Nix store and games fill it quietly,
          # and a full disk breaks builds, so it warns well before that.
          disk = {
            path = "/";
            format = "󰋊 {percentage_used}%";
            interval = 30;
            states = {
              warning = 85;
              critical = 93;
            };
            tooltip-format = "{free} free of {total}\n{used} used";
            on-click = "${popup.disk}";
          };

          memory = {
            format = " {percentage}%";
            interval = 5;
            tooltip-format = "{used:0.1f} of {total:0.1f} GiB in use\n{avail:0.1f} GiB available\nSwap {swapUsed:0.1f} / {swapTotal:0.1f} GiB";
            on-click = "${popup.btop}";
          };

          pulseaudio = {
            format = "{icon} {volume}%";
            format-muted = " muted";
            # Same 150% ceiling as the volume keys and pulsemixer; the bar caps at 100 by default.
            max-volume = 150;
            scroll-step = 5;
            format-icons = [ "" "" "" ];
            tooltip-format = "{desc}\n{volume}%";
            on-click = "${popup.mixer}";
            on-click-right = "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle";
          };

          network = {
            format-wifi = "";
            interval = 5;
            on-click = "${popup.wifi}";
            on-click-right = "${popup.network}"; # nmtui
            tooltip-format-wifi = "{essid}  ({signalStrength}%)\n{ipaddr}\n↓ {bandwidthDownBytes}   ↑ {bandwidthUpBytes}";
            format-ethernet = " {ifname}";
            format-disconnected = " offline";
            tooltip-format = "{ipaddr}/{cidr}";
          };

          battery = {
            states.critical = 15;
            format = "{icon} {capacity}%";
            format-icons = [ "" "" "" "" "" ];
            format-charging = " {capacity}%";
          };

          bluetooth = {
            format = "";
            format-connected = " {device_alias}";
            format-connected-battery = " {device_alias} {device_battery_percentage}%";
            tooltip-format = "{controller_alias}\t{controller_address}\n\n{num_connections} connected";
            tooltip-format-connected = "{controller_alias}\t{controller_address}\n\n{num_connections} connected\n\n{device_enumerate}";
            tooltip-format-enumerate-connected = "{device_alias}\t{device_address}";
            tooltip-format-enumerate-connected-battery = "{device_alias}\t{device_address}\t{device_battery_percentage}%";
            on-click = "${popup.bluetui}";
            on-click-right = "${popup.bluetooth}"; # Blueman
          };

          tray = {
            icon-size = 18;
            spacing = 10;
          };
        };
      };
      style = ''
        /* Sampled from the reference: crimson hair #a40132 / #d3214c with its magenta
           edge #aa1091, royal navy #1f3baa, electric blue #09b6fe, cyan aura #5df1fc.
           Every island carries the whole blend; icons stay white. */
        /* Tabular numerals: every digit is the same width, so a value going from 31%
           to 11% no longer shrinks the whole group. Width only changes when a digit
           is added or dropped. */
        * { font-family: "Inter", "Symbols Nerd Font", sans-serif; font-size: 13px; font-weight: 600; min-height: 0; font-feature-settings: "tnum"; border: none; border-radius: 0; box-shadow: none; text-shadow: none; }
        window#waybar { background: transparent; color: #ffffff; }
        .modules-left, .modules-center, .modules-right { border-radius: 14px; padding: 0 6px; text-shadow: 0 1px 2px rgba(20,0,24,0.65); }
        tooltip { background: rgba(30,8,36,0.97); border: 1px solid rgba(93,241,252,0.45); border-radius: 12px; }
        tooltip label { color: #ffffff; }
        /* Fades are for hovering only. Declared on the plain state they also run at
           startup, and the bar (reopened on every show) looks like it is still
           loading. The workspace pill may still grow into place. */
        #workspaces button { transition: padding 180ms ease; }
        #workspaces button { margin: 3px 2px; padding: 0 9px; border-radius: 9px; color: rgba(255,255,255,0.66); }
        #workspaces button:hover { background: rgba(255,255,255,0.18); color: #ffffff; transition: background-color 180ms ease, color 180ms ease, padding 180ms ease; }
        #window { margin: 0 10px; color: rgba(255,255,255,0.90); font-weight: 500; }
        #clock { padding: 0 14px; }
        /* Mouse window control: just a quiet icon among the other indicators. */
        #submap { margin: 3px 1px; padding: 0 9px; border-radius: 9px; color: #ffffff; background: rgba(255,255,255,0.16); }
        /* Voice keys: hidden until voxtype is listening or transcribing. */
        #custom-voice { margin: 3px 1px; padding: 0 9px; border-radius: 9px; }
        #custom-voice.recording { color: #ffffff; background: rgba(255, 255, 255, 0.16); }
        #custom-voice.transcribing { color: rgba(255, 255, 255, 0.60); }

        #custom-wallpaper, #custom-display, #custom-animations, #custom-cube, #cpu, #memory, #disk, #bluetooth, #pulseaudio, #network, #battery { margin: 3px 1px; padding: 0 9px; border-radius: 9px; }
        #custom-wallpaper, #custom-display, #custom-animations, #custom-cube { color: rgba(255,255,255,0.38); }
        #custom-wallpaper.on, #custom-display.extend, #custom-display.mirror, #custom-animations.on, #custom-cube.on { color: #ffffff; }
        #custom-wallpaper:hover, #custom-display:hover, #custom-animations:hover, #custom-cube:hover, #cpu:hover, #memory:hover, #disk:hover, #bluetooth:hover, #pulseaudio:hover, #network:hover, #battery:hover { background: rgba(255,255,255,0.18); transition: background-color 180ms ease; }
        #custom-wallpaper:active, #custom-display:active, #custom-animations:active, #custom-cube:active, #cpu:active, #memory:active, #disk:active, #bluetooth:active, #pulseaudio:active, #network:active, #battery:active { background: rgba(255,255,255,0.28); }
        #custom-display.none { padding: 0; margin: 0; min-width: 0; }
        #disk.warning { color: #ffd54a; }
        #disk.critical { color: #ffffff; background: rgba(222, 31, 61, 0.55); }
        #pulseaudio.muted, #network.disconnected, #battery.critical:not(.charging) { color: #ffd54a; }
        #tray { padding: 0 8px; }
        .modules-left, .modules-center, .modules-right { background: linear-gradient(100deg, rgba(112,2,40,0.82), rgba(72,10,84,0.72) 45%, rgba(20,36,112,0.74) 70%, rgba(6,86,150,0.82)); border: 1px solid rgba(93,241,252,0.34); box-shadow: inset 0 -2px 0 rgba(9,182,254,0.55), inset 0 1px 0 rgba(255,80,130,0.40); }
        #workspaces button.active { background: linear-gradient(135deg, #d3214c, #aa1091 50%, #09b6fe); color: #ffffff; padding: 0 16px; }
      '';
    };

    # pulsemixer: TUI volume control. It reads ~/.config/pulsemixer.cfg (an
    # earlier pulsemixer/config here was in a place it never looked). Keys are
    # single characters or curses constants, so Ctrl combinations cannot be bound.
    xdg.configFile."pulsemixer.cfg".text = ''
      [general]
      # h/l change the volume by step, H/L by step-big (percent).
      step = 5
      step-big = 10

      [keys]
      # Move: hjkl, g/G for first/last, arrows and Home/End as well.
      up        = k, KEY_UP, KEY_PPAGE
      down      = j, KEY_DOWN, KEY_NPAGE
      left      = h, KEY_LEFT
      right     = l, KEY_RIGHT
      left-big  = H, KEY_SLEFT
      right-big = L, KEY_SRIGHT
      top       = g, KEY_HOME
      bottom    = G, KEY_END
      # Tabs: o = Output, i = Input, c = Cards. [ and ] step through them
      # (the first key listed is the one shown in the header).
      mode1     = o, KEY_F1
      mode2     = i, KEY_F2
      mode3     = c, KEY_F3
      next-mode = ], KEY_TAB
      prev-mode = [, KEY_BTAB
      mute      = m
      lock      = ' '
      quit      = q, KEY_ESC
    '';
    programs.rofi = {
      enable = true;
      package = pkgs.rofi;
      theme = "Arc-Dark";
      settings = {
        modi = "drun,run,window";
        show-icons = true;
        drun-display-format = "{name}";
        disable-history = false;
        sidebar-mode = false;
        font = "JetBrains Mono 12";
        width = 600;
        height = 400;
        location = 0;
        xoffset = 0;
        yoffset = 0;
        columns = 1;
        fixed-num-lines = true;
        hide-scrollbar = true;
        terminal = "kitty";
        ssh-client = "ssh";
        ssh-command = "{terminal} -e {ssh-client} {host}";
        run-command = "{cmd}";
        run-list-command = "";
        run-shell-command = "{terminal} -e {cmd}";
        window-command = "xkill -id {window}";
        drun-match-fields = "name,generic,exec,categories";
        drun-categories = "";
        window-match-fields = "all";
        icon-theme = "Papirus-Dark";
        application-fallback-icon = "";
      };
    };

    # Enable necessary services
    # Notifications: ink glass to match the bar. Blur comes from the layerrule
    # above; the rim colour carries the urgency (blue for normal, crimson for
    # critical, quiet for low). Colour is limited to that and the progress bar.
    services.dunst = {
      enable = true;
      settings = {
        global = {
          # Placement: top right, just under the bar.
          follow = "mouse";
          origin = "top-right";
          offset = "(8, 8)";
          width = 360;
          height = "(0, 220)";
          notification_limit = 5;
          gap_size = 8;

          # Shape
          corner_radius = 14;
          frame_width = 1;
          padding = 12;
          horizontal_padding = 14;
          text_icon_padding = 12;
          separator_height = 0;
          transparency = 0;

          # Text
          font = "Inter 11";
          format = "<b>%s</b>\\n%b";
          alignment = "left";
          vertical_alignment = "center";
          markup = "full";
          word_wrap = true;
          ellipsize = "end";
          show_age_threshold = 60;
          indicate_hidden = true;
          show_indicators = false;

          # Icons
          icon_position = "left";
          min_icon_size = 36;
          max_icon_size = 48;
          icon_corner_radius = 10;
          enable_recursive_icon_lookup = true;
          # Looked up by theme name (Papirus comes from theme.nix). The iconTheme
          # option only writes an old-style path list that dunst 1.13 ignores.
          icon_theme = "Papirus-Dark";

          # Progress bar (volume, brightness): the theme's crimson into blue.
          progress_bar = true;
          progress_bar_height = 6;
          progress_bar_frame_width = 0;
          progress_bar_corner_radius = 3;
          highlight = "#de1f3d, #09b6fe";

          # Repeats stack into one with a count instead of piling up.
          stack_duplicates = true;
          hide_duplicate_count = false;

          # Click: left dismisses, middle runs the action, right clears all.
          mouse_left_click = "close_current";
          mouse_middle_click = "do_action, close_current";
          mouse_right_click = "close_all";

          sticky_history = true;
          history_length = 20;
          idle_threshold = 120;
          dmenu = "${pkgs.rofi}/bin/rofi -dmenu -p dunst:";
          browser = "zen-browser";
          always_run_script = true;
          title = "Dunst";
          class = "Dunst";
        };

        urgency_low = {
          background = "#16122aE6";
          foreground = "#d9d4e8";
          frame_color = "#ffffff33";
          timeout = 4;
        };
        urgency_normal = {
          background = "#16122aE6";
          foreground = "#f6f3fb";
          frame_color = "#4ed0f966";
          timeout = 7;
        };
        urgency_critical = {
          background = "#2a0c1cE6";
          foreground = "#ffffff";
          frame_color = "#de1f3dCC";
          timeout = 0;
        };
      };
    };
  };
}
