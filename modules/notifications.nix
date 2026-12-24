{ config, lib, pkgs, ... }:

with lib;

# Notification popups and history panel (SwayNotificationCenter).
#
# It is styled with CSS like waybar, so the cards carry the same crimson to
# blue blend, rim and radius as the bar's islands. They are darker than the
# bar because they hold paragraphs of text. Hyprland adds the blur through the
# layer rules below.
let
  cfg = config.djh.notifications;
  client = "${config.services.swaync.package}/bin/swaync-client";
in
{
  options.djh.notifications = {
    enable = mkEnableOption "themed notification popups and history panel";
  };

  config = mkIf cfg.enable {
    services.swaync = {
      enable = true;

      # Popups slide in but upstream only collapses them on the way out, and
      # its easing is so front-loaded that the slide is barely seen. Neither is
      # configurable. --replace-fail stops the build if an update moves these.
      package = pkgs.swaynotificationcenter.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/notificationWindow/notificationWindow.vala \
            --replace-fail 'animation_remove_child_type = AnimatedListItem.ChildAnimationType.NONE' \
                           'animation_remove_child_type = AnimatedListItem.ChildAnimationType.SLIDE_FROM_RIGHT'
          substituteInPlace src/animatedList/animatedListItem.vala \
            --replace-fail 'Adw.Easing.EASE_OUT_QUINT' 'Adw.Easing.EASE_OUT_CUBIC'
        '';
      });

      settings = {
        positionX = "right";
        positionY = "top";
        layer = "overlay";
        control-center-layer = "top";
        layer-shell = true;
        cssPriority = "user";
        ignore-gtk-theme = true;

        # Popups. The card's own margin (see the style) sets the gap to the
        # screen edge, so the window is wider than the card by that much.
        notification-window-width = 336;
        timeout-low = 4;
        timeout = 7;
        timeout-critical = 0; # stays until dismissed
        transition-time = 180;
        relative-timestamps = true;
        notification-grouping = true;
        image-visibility = "when-available";
        notification-body-image-height = 130;
        notification-body-image-width = 290;
        # Offers a button that copies the code out of a sign-in message.
        notification-2fa-action = true;
        notification-inline-replies = true;

        # History panel
        control-center-width = 372;
        control-center-margin-top = 8;
        control-center-margin-right = 8;
        control-center-margin-bottom = 8;
        control-center-height = 620;
        fit-to-screen = false;
        hide-on-clear = true;
        hide-on-action = true;
        text-empty = "All caught up";

        widgets = [ "title" "dnd" "mpris" "notifications" ];
        widget-config = {
          title = {
            text = "Notifications";
            clear-all-button = true;
            button-text = "Clear";
          };
          dnd.text = "Do not disturb";
          mpris = {
            autohide = true;
            show-album-art = "when-available";
          };
          notifications.vexpand = true;
        };
      };

      style = ''
        :root {
          --text: #f6f3fb;
          --text-soft: rgba(246, 243, 251, 0.76);
          --text-faint: rgba(246, 243, 251, 0.46);
          --rim: rgba(93, 241, 252, 0.26);
          --hover: rgba(255, 255, 255, 0.10);
          --press: rgba(255, 255, 255, 0.18);
          --accent: linear-gradient(90deg, #d3214c, #aa1091 50%, #09b6fe);
          /* The bar's gradient, darkened for reading. */
          --glass: linear-gradient(100deg, rgba(58, 8, 36, 0.74), rgba(34, 12, 52, 0.70) 45%, rgba(16, 24, 68, 0.70) 75%, rgba(8, 46, 88, 0.74));
          --glass-critical: linear-gradient(100deg, rgba(150, 10, 48, 0.82), rgba(84, 10, 50, 0.78) 55%, rgba(40, 14, 58, 0.76));
          --notification-icon-size: 32px;
          --notification-group-icon-size: 18px;
          --mpris-album-art-icon-size: 64px;
        }

        * { font-family: "Inter", "Symbols Nerd Font", sans-serif; text-shadow: none; }

        notificationwindow, blankwindow, .blank-window, .floating-notifications { background: transparent; }

        /* Card */
        .notification-row, .notification-row:focus { background: none; outline: none; }
        .notification-row .notification-background { padding: 8px 8px 0 8px; }
        .notification-row .notification-background .notification {
          background: var(--glass);
          border: 1px solid var(--rim);
          border-radius: 12px;
          box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.07);
          padding: 0;
        }
        .notification-row .notification-background .notification.low { border-color: rgba(255, 255, 255, 0.12); }
        .notification-row .notification-background .notification.critical {
          background: var(--glass-critical);
          border-color: rgba(255, 92, 128, 0.62);
        }
        .notification-row .notification-background .notification .notification-default-action {
          background: transparent;
          border-radius: 12px;
          padding: 9px 12px;
          transition: background-color 180ms ease;
        }
        .notification-row .notification-background .notification .notification-default-action:hover { background: rgba(255, 255, 255, 0.05); }
        .notification-row .notification-background .notification .notification-default-action:not(:only-child) { border-radius: 12px 14px 0 0; }

        /* A slight pop as a card slides in, on the same curve as new windows. */
        @keyframes arrive { from { transform: scale(0.90); } to { transform: scale(1); } }
        .floating-notifications .notification { animation: arrive 420ms cubic-bezier(0.2, 1.15, 0.3, 1); }

        /* Icon and text */
        .notification-content .image { border-radius: 8px; margin: 0 10px 0 0; }
        /* The small badge usually just repeats the icon it sits on. */
        .notification-content .app-icon { opacity: 0; }
        .notification-content .text-box .summary { font-size: 13px; font-weight: 600; color: var(--text); }
        .notification-content .text-box .time { font-size: 10px; font-weight: 500; color: var(--text-faint); margin: 2px 0 0 10px; }
        .notification-content .text-box .body { font-size: 12px; font-weight: 400; color: var(--text-soft); margin-top: 1px; }
        .notification-content .body-image { background: transparent; border-radius: 10px; margin-top: 4px; }

        /* Level bar, for battery and anything else that sends a percentage. */
        .notification-content progressbar { margin-top: 4px; }
        .notification-content progressbar trough { min-height: 4px; border: none; border-radius: 3px; background: rgba(255, 255, 255, 0.14); }
        .notification-content progressbar progress { min-height: 4px; border: none; border-radius: 3px; background: var(--accent); }
        .notification.critical .notification-content progressbar progress { background: #ffffff; }

        /* Buttons */
        .notification-row .notification-background .notification .notification-alt-actions { background: none; padding: 0 8px 9px 8px; }
        .notification-row .notification-background .notification .notification-action { margin: 0 4px; padding: 0; background: none; }
        .notification-row .notification-background .notification .notification-action > button,
        .widget-title > button,
        .notification-content .inline-reply .inline-reply-button {
          background: var(--hover);
          border: none;
          border-radius: 9px;
          box-shadow: none;
          color: var(--text);
          font-size: 12px;
          font-weight: 600;
          min-height: 24px;
          padding: 0 12px;
          transition: background-color 180ms ease;
        }
        .notification-row .notification-background .notification .notification-action > button:hover,
        .widget-title > button:hover,
        .notification-content .inline-reply .inline-reply-button:hover { background: var(--press); }
        .notification-content .inline-reply .inline-reply-entry {
          background: rgba(0, 0, 0, 0.26);
          border: 1px solid rgba(255, 255, 255, 0.10);
          border-radius: 9px;
          color: var(--text);
          font-size: 13px;
          min-height: 28px;
        }

        /* Appears on hover, over the timestamp. */
        .close-button {
          background: #3a2450;
          border: none;
          border-radius: 100%;
          box-shadow: none;
          color: var(--text);
          margin: 14px 14px 0 0;
          min-width: 20px;
          min-height: 20px;
          padding: 0;
        }
        .close-button:hover { background: #d3214c; }

        /* History panel */
        .control-center {
          background: linear-gradient(160deg, rgba(46, 8, 34, 0.80), rgba(26, 12, 46, 0.78) 45%, rgba(10, 28, 66, 0.80));
          border: 1px solid var(--rim);
          border-radius: 18px;
          color: var(--text);
          padding: 8px;
        }
        .control-center .control-center-list { background: transparent; }
        .control-center .control-center-list-placeholder { color: var(--text-soft); opacity: 0.6; }
        /* Flat inside the panel: glass on glass turns muddy. */
        .control-center .control-center-list .notification { background: rgba(255, 255, 255, 0.06); border-color: rgba(255, 255, 255, 0.08); box-shadow: none; }
        .control-center .control-center-list .notification.critical { background: rgba(211, 33, 76, 0.34); border-color: rgba(255, 92, 128, 0.40); }
        .control-center .control-center-list .notification .notification-default-action:hover { background: rgba(255, 255, 255, 0.05); }

        /* Stacked cards of one app need a solid face or they show through. */
        .notification-group:focus { background: none; }
        .notification-group.collapsed .notification-row .notification { background: #2b1b40; }
        .notification-group.collapsed .notification-row .notification.critical { background: #6b1238; }
        .notification-group.collapsed:hover .notification-row:not(:only-child) .notification { background: #35234d; }
        .notification-group .notification-group-headers, .notification-group .notification-group-buttons { margin: 6px 10px 0 10px; color: var(--text-soft); }
        .notification-group .notification-group-headers .notification-group-header { font-size: 13px; font-weight: 600; color: var(--text-soft); }

        /* Widgets */
        .widget { margin: 4px 8px; padding: 4px; background: none; }
        .widget-notifications { margin: 4px 0; padding: 0; }
        .widget-title > label { font-size: 17px; font-weight: 700; }
        .widget-dnd label { font-size: 13px; font-weight: 500; color: var(--text-soft); }
        .widget-dnd switch { background: rgba(255, 255, 255, 0.14); border: none; border-radius: 12px; box-shadow: none; min-height: 22px; }
        .widget-dnd switch:checked { background: var(--accent); }
        .widget-dnd switch slider { background: #ffffff; border: none; border-radius: 10px; box-shadow: none; min-width: 18px; min-height: 18px; margin: 2px; }
        .widget-mpris { padding: 0; }
        .widget-mpris .widget-mpris-player { margin: 4px; border-radius: 12px; box-shadow: none; }
        .widget-mpris .widget-mpris-player .mpris-overlay { padding: 12px; background: rgba(18, 8, 32, 0.62); }
        .widget-mpris .widget-mpris-player .mpris-overlay .widget-mpris-album-art { border-radius: 10px; box-shadow: none; }
        .widget-mpris .widget-mpris-player .mpris-overlay .widget-mpris-title { font-size: 14px; font-weight: 600; }
        .widget-mpris .widget-mpris-player .mpris-overlay .widget-mpris-subtitle { font-size: 12px; }
      '';
    };

    wayland.windowManager.hyprland.settings = {
      # Blur only behind the cards: ignore_alpha leaves the clear space around
      # them untouched.
      layerrule = [
        "blur on, match:namespace swaync-notification-window"
        "ignore_alpha 0.3, match:namespace swaync-notification-window"
        "blur on, match:namespace swaync-control-center"
        "ignore_alpha 0.3, match:namespace swaync-control-center"
      ];
      bind = [
        "SUPER, n, exec, ${client} -t -sw" # Open or close the history panel
        "SUPER_SHIFT, n, exec, ${client} -d -sw" # Toggle do not disturb
      ];
    };

    # The bell. Its place in the bar is set in hyprland.nix.
    programs.waybar.settings.mainBar."custom/notifications" = {
      exec = "${client} -swb";
      return-type = "json";
      format = "{icon}";
      format-icons = {
        none = "󰂚";
        notification = "󱅫";
        dnd-none = "󰂛";
        dnd-notification = "󰂛";
        inhibited-none = "󰂚";
        inhibited-notification = "󱅫";
        dnd-inhibited-none = "󰂛";
        dnd-inhibited-notification = "󰂛";
      };
      tooltip-format = "{} notifications";
      on-click = "${client} -t -sw";
      on-click-right = "${client} -d -sw";
      escape = true;
    };
  };
}
