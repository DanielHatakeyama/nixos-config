{ config, lib, pkgs, ... }:

with lib;

# Launcher (rofi), opened and closed with SUPER+space.
#
# The first tab searches everything at once: apps, open windows, tmux sessions
# and power actions. Tab and Shift+Tab step through the others, which add a
# calculator and emoji. Enter copies a sum or an emoji. Ctrl+J and Ctrl+K move
# through the list.
#
# The colours are those of the notification cards; Hyprland adds the blur
# through the layer rules below.
let
  cfg = config.djh.launcher;

  rofi = "${config.programs.rofi.finalPackage}/bin/rofi";
  hyprctl = "${pkgs.hyprland}/bin/hyprctl";
  jq = getExe pkgs.jq;
  kitty = getExe config.programs.kitty.package;
  tmux = getExe config.programs.tmux.package;
  wlCopy = "${pkgs.wl-clipboard}/bin/wl-copy";

  toggle = pkgs.writeShellScript "launcher-toggle" ''
    # The emoji plugin reads its options from the command line only.
    ${pkgs.procps}/bin/pkill -x rofi || exec ${rofi} -show combi -emoji-mode copy
  '';

  # Rofi script modes run once to list their rows, then again with the chosen
  # row's "info" in ROFI_INFO. Rofi waits for their output to close, so
  # anything they start has to be detached.
  row = ''
    row() { # text, hint, icon, info
      printf "%s  <span size='small' alpha='55%%'>%s</span>\0icon\x1f%s\x1finfo\x1f%s\n" "$@"
    }
    detach() { ${pkgs.util-linux}/bin/setsid -f "$@" > /dev/null 2>&1; }
  '';

  tmuxMode = pkgs.writeShellScript "launcher-tmux" ''
    ${row}
    # The desktop session may lack the variable that shells get.
    export TMUX_TMPDIR="''${TMUX_TMPDIR:-$XDG_RUNTIME_DIR}"

    if [ -z "$ROFI_INFO" ]; then
      printf '\0markup-rows\x1ftrue\n'
      ${tmux} list-sessions -F '#{?session_last_attached,#{session_last_attached},0} #{session_windows} #{session_name}' 2>/dev/null \
        | sort -rn | while read -r _ windows name; do
          if [ "$windows" = 1 ]; then hint="tmux"; else hint="tmux, $windows windows"; fi
          row "$name" "$hint" utilities-terminal "$name"
        done
      exit
    fi

    # Already open somewhere: walk up from the tmux client to the terminal
    # window that holds it, and focus that instead of opening a second view.
    pid=$(${tmux} list-clients -t "=$ROFI_INFO" -F '#{client_pid}' | head -1)
    windows=$(${hyprctl} clients -j)
    while [ "''${pid:-0}" -gt 1 ]; do
      address=$(${jq} -r --argjson pid "$pid" 'first(.[] | select(.pid == $pid) | .address) // empty' <<< "$windows")
      if [ -n "$address" ]; then
        ${hyprctl} dispatch focuswindow "address:$address" > /dev/null
        exit
      fi
      pid=$(${pkgs.procps}/bin/ps -o ppid= -p "$pid" | tr -d ' ')
    done
    detach ${kitty} ${tmux} attach-session -t "=$ROFI_INFO"
  '';

  # Everything that would close open work asks first, with Cancel preselected.
  powerRun = pkgs.writeShellScript "launcher-power-run" ''
    if [ "$1" != "Sleep" ]; then
      answer=$(printf 'Cancel\n%s\n' "$1" \
        | ${rofi} -dmenu -no-custom -pid "$XDG_RUNTIME_DIR/rofi-confirm.pid" -p "$1?" \
            -theme-str 'window { width: 340px; } listview { lines: 2; } mode-switcher { enabled: false; } entry { placeholder: ""; }')
      [ "$answer" = "$1" ] || exit 0
    fi
    case "$1" in
      Sleep) systemctl suspend ;;
      "Log out") ${hyprctl} dispatch exit ;;
      Restart) systemctl reboot ;;
      "Shut down") systemctl poweroff ;;
    esac
  '';

  powerMode = pkgs.writeShellScript "launcher-power" ''
    ${row}
    if [ -z "$ROFI_INFO" ]; then
      printf '\0markup-rows\x1ftrue\n'
      row "Sleep" "power" system-suspend "Sleep"
      row "Log out" "power" system-log-out "Log out"
      row "Restart" "power" system-reboot "Restart"
      row "Shut down" "power" system-shutdown "Shut down"
      exit
    fi
    detach ${powerRun} "$ROFI_INFO"
  '';

  # Without a history the plugin still shows its first row, but blank. Label it
  # with what Enter does. --replace-fail stops the build if an update moves it.
  calc = pkgs.rofi-calc.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/calc.c \
        --replace-fail 'return g_strdup("");' 'return g_strdup("Copy answer");'
    '';
  });

  theme = pkgs.writeText "launcher.rasi" ''
    * {
      font: "Inter Medium 12";
      text: #f6f3fb;
      soft: #f6f3fb99;
      faint: #f6f3fb66;
      rim: #5df1fc42;
      background-color: transparent;
      text-color: @text;
    }

    window {
      location: center;
      anchor: center;
      width: 640px;
      border: 1px;
      border-color: @rim;
      border-radius: 18px;
      background-image: linear-gradient(to right, #3a0824d1, #220c34cc, #101844cc, #082e58d1);
    }
    mainbox { padding: 14px; spacing: 12px; children: [ inputbar, message, listview, mode-switcher ]; }

    inputbar {
      padding: 13px 16px;
      spacing: 12px;
      border-radius: 12px;
      background-color: #ffffff14;
      children: [ prompt, entry, num-filtered-rows ];
    }
    prompt {
      expand: false;
      text-color: #5df1fc;
      font: "Inter SemiBold 14";
      vertical-align: 0.5;
    }
    /* rofi reads from the first quote on a line to the last, so quoted values
       each need a line of their own. */
    entry {
      expand: true;
      font: "Inter Medium 14";
      placeholder: "Search";
      placeholder-color: @faint;
      cursor-color: #5df1fc;
      vertical-align: 0.5;
    }
    num-filtered-rows { expand: false; text-color: @faint; vertical-align: 0.5; }

    message { padding: 10px 16px; border-radius: 12px; background-color: #ffffff0f; }
    error-message { padding: 18px; }

    listview { lines: 8; columns: 1; spacing: 3px; fixed-height: true; scrollbar: false; cycle: true; }
    element { padding: 8px 12px; spacing: 14px; border-radius: 11px; cursor: pointer; }
    element selected { background-image: linear-gradient(to right, #d3214ccc, #aa1091b3, #1f3baab3, #09b6fea6); }
    element-icon { size: 28px; cursor: inherit; }
    element-text { vertical-align: 0.5; cursor: inherit; highlight: bold #5df1fc; }
    element-text selected { highlight: bold underline #ffffff; }

    mode-switcher { spacing: 6px; }
    button { padding: 7px; border-radius: 9px; text-color: @soft; font: "Inter SemiBold 10"; cursor: pointer; }
    button selected { background-color: #ffffff21; text-color: @text; }
  '';
in
{
  options.djh.launcher = {
    enable = mkEnableOption "themed launcher for apps, windows, tmux sessions, sums and emoji";
  };

  config = mkIf cfg.enable {
    programs.rofi = {
      enable = true;
      plugins = [ calc pkgs.rofi-emoji ];
      theme = "${theme}";
      extraConfig = {
        modes = "combi,window,calc,emoji,tmux:${tmuxMode},power:${powerMode}";
        combi-modes = "drun,window,tmux,power";
        combi-hide-mode-prefix = true;
        display-combi = "All";
        display-window = "Windows";
        display-calc = "Calculator";
        display-emoji = "Emoji";
        display-tmux = "Sessions";
        display-power = "Power";

        show-icons = true;
        icon-theme = "Papirus-Dark";
        terminal = kitty;
        drun-display-format = "{name}[  <span size='small' alpha='55%'>{generic}</span>]";
        drun.fallback-icon = "application-x-executable";
        drun-match-fields = "name,generic,keywords";
        window-format = "{t}  <span size='small' alpha='55%'>{c}</span>";

        # Every word typed has to appear somewhere, in any order. Fuzzy matching
        # finds far too much among 1500 emoji and long window titles.
        matching = "normal";
        sort = true;
        sorting-method = "fzf";

        # Enter copies the answer straight away instead of filing it in a history.
        calc = {
          calc-command = "echo -n '{result}' | ${wlCopy}";
          no-history = true;
          terse = true;
          hint-result = "= ";
          hint-welcome = "Type a sum, or a conversion like 5 miles to km";
        };

        # Tab moves between tabs and Ctrl+J/K between rows, so the keys that
        # rofi gives those by default have to be released first.
        kb-element-next = "";
        kb-element-prev = "";
        kb-mode-next = "Tab,Shift+Right,Control+Tab";
        kb-mode-previous = "ISO_Left_Tab,Shift+Left,Control+ISO_Left_Tab";
        kb-remove-to-eol = "";
        kb-accept-entry = "Return,KP_Enter";
        kb-row-down = "Down,Control+n,Control+j";
        kb-row-up = "Up,Control+p,Control+k";
      };
    };

    wayland.windowManager.hyprland.settings = {
      layerrule = [
        "blur on, match:namespace rofi"
        "ignore_alpha 0.3, match:namespace rofi"
        "animation popin 92%, match:namespace rofi"
      ];
      bind = [ "SUPER, space, exec, ${toggle}" ];
    };
  };
}
