{ config, lib, pkgs, ... }:

with lib;

# Launcher (rofi). Two hotkeys open it, switch to their part if another is
# showing, and close it if theirs already is:
#
#   SUPER+space   everything: apps, windows, tmux sessions, power
#   SUPER+c       ask Claude
#
# Windows, sessions, emoji and power have tabs, reached from inside with the
# leader key below. Power also switches between the laptop's power modes.
#
# Text typed into "everything" that matches nothing is a question for Claude,
# or a web search if it holds a DuckDuckGo bang (`!yt lofi`, `lofi !yt`).
# Ctrl+Enter sends the text there even when something does match.
#
# Inside, Space is a leader key while nothing is typed yet: Space then c goes to
# Claude, w to windows, and so on (the tabs show the letters), Space twice to
# everything. Shift+J/K or Ctrl+J/K move, Ctrl+1 to Ctrl+8 pick a row, Tab changes
# tab. In the Claude tab Shift+J/K type capitals, since that is for writing.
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
  claude = getExe config.programs.claude-code.package;
  wlCopy = "${pkgs.wl-clipboard}/bin/wl-copy";
  pgrep = "${pkgs.procps}/bin/pgrep";

  # Small windows: a labelled prompt instead of the search icon, and no tabs.
  dialog = "-theme-str 'inputbar { children: [ prompt, entry ]; } mode-switcher { enabled: false; }'";

  # launcher <mode>
  launcher = pkgs.writeShellScript "launcher" ''
    open=$(${pkgs.procps}/bin/ps -o args= -C rofi)
    if [ -n "$open" ]; then
      ${pkgs.procps}/bin/pkill -x rofi
      for _ in $(seq 50); do ${pgrep} -x rofi > /dev/null || break; sleep 0.01; done
    fi
    case "$1" in
      claude)
        # Also closes an answer that is showing.
        case "$open" in *"-p Claude"*) exit ;; esac
        hint="Ask Claude anything"
        ;;
      combi) hint="Search, ask Claude, or !yt" ;;
      *) hint="Search" ;;
    esac
    case "$open" in *"-show $1 "*) exit ;; esac
    # The emoji plugin reads its options from the command line only.
    exec ${rofi} -show "$1" -emoji-mode copy -theme-str "entry { placeholder: \"$hint\"; }"
  '';

  # ask <question>: answers in a small window, where typing asks a follow-up.
  # Uses the Claude Code sign-in, so it counts towards the subscription.
  # Claude can search the web here and nothing else: no files, no commands.
  ask = pkgs.writeShellScript "launcher-ask" ''
    dialog() { ${rofi} -pid "$XDG_RUNTIME_DIR/rofi-ask.pid" -dmenu -i -p Claude ${dialog} "$@"; }
    escape() { ${pkgs.gnused}/bin/sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }

    cd "$HOME" || exit
    id=$(< /proc/sys/kernel/random/uuid)
    session=(--session-id "$id")
    tmp=$(mktemp -d) || exit
    trap 'rm -rf "$tmp"' EXIT

    question="$1"

    while [ -n "$question" ]; do
      # Whichever ends first decides: the answer arriving closes the waiting
      # window, and closing the waiting window cancels the request.
      timeout 90 ${claude} -p --safe-mode --strict-mcp-config \
        --model ${cfg.model} --effort low "''${session[@]}" \
        --tools WebSearch --allowedTools WebSearch \
        --system-prompt ${escapeShellArg cfg.prompt} \
        <<< "$question" > "$tmp/answer" 2> "$tmp/error" &
      request=$!
      ${rofi} -pid "$XDG_RUNTIME_DIR/rofi-ask.pid" -e "Asking Claude…" &
      waiting=$!
      wait -n -p ended "$request" "$waiting"
      status=$?
      if [ "$ended" = "$waiting" ]; then
        kill "$request" 2> /dev/null
        exit
      fi
      kill "$waiting" 2> /dev/null
      wait "$waiting" 2> /dev/null

      if [ "$status" != 0 ]; then
        ${rofi} -pid "$XDG_RUNTIME_DIR/rofi-ask.pid" -e "Claude did not answer. $(tail -n 4 "$tmp/answer" "$tmp/error" -q)"
        exit
      fi

      session=(--resume "$id")
      choice=$(printf 'Copy answer\nOpen in Claude Code\n' | dialog -mesg "$(escape < "$tmp/answer")" \
        -theme-str 'listview { lines: 2; } entry { placeholder: "Ask a follow-up"; }') || exit
      case "$choice" in
        "Copy answer") printf '%s' "$(< "$tmp/answer")" | ${wlCopy}; exit ;;
        "Open in Claude Code") exec ${kitty} ${claude} --resume "$id" ;;
        *) question="$choice" ;;
      esac
    done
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

  # Lists nothing. It comes first in "everything" because rofi gives the first
  # mode any text that matched no row.
  textMode = pkgs.writeShellScript "launcher-text" ''
    ${row}
    [ "$ROFI_RETV" = 2 ] && [ -n "$1" ] || exit 0
    if [[ "$1" =~ ^![a-zA-Z0-9] || "$1" =~ [[:space:]]![a-zA-Z0-9]+[[:space:]]*$ ]]; then
      detach ${pkgs.xdg-utils}/bin/xdg-open "https://duckduckgo.com/?q=$(${jq} -rn --arg q "$1" '$q | @uri')"
    else
      detach ${ask} "$1"
    fi
  '';

  claudeMode = pkgs.writeShellScript "launcher-claude" ''
    ${row}
    [ "$ROFI_RETV" = 2 ] && [ -n "$1" ] && detach ${ask} "$1"
    exit 0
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
        | ${rofi} -dmenu -no-custom -kb-row-down Down,Control+j,J -kb-row-up Up,Control+k,K -pid "$XDG_RUNTIME_DIR/rofi-confirm.pid" -p "$1?" \
            ${dialog} -theme-str 'window { width: 340px; } listview { lines: 2; } entry { placeholder: ""; }')
      [ "$answer" = "$1" ] || exit 0
    fi
    case "$1" in
      Sleep) systemctl suspend ;;
      "Log out") ${hyprctl} dispatch exit ;;
      Restart) systemctl reboot ;;
      "Shut down") systemctl poweroff ;;
    esac
  '';

  # The laptop's power modes, switched by power-profiles-daemon. That is a system
  # service, enabled in /etc/nixos; without it these rows do not appear.
  profile = "net.hadess.PowerProfiles /net/hadess/PowerProfiles net.hadess.PowerProfiles ActiveProfile";
  busctl = "${pkgs.systemd}/bin/busctl --system";

  profileRun = pkgs.writeShellScript "launcher-profile-run" ''
    if error=$(${busctl} set-property ${profile} s "$1" 2>&1); then
      message="$2"
    else
      message="Could not switch to $2: $error"
    fi
    ${pkgs.libnotify}/bin/notify-send -a Power -i "$3" -h string:x-canonical-private-synchronous:power-mode "Power mode" "$message"
  '';

  powerMode = pkgs.writeShellScript "launcher-power" ''
    ${row}
    if [ -z "$ROFI_INFO" ]; then
      printf '\0markup-rows\x1ftrue\n'
      row "Sleep" "power" system-suspend "Sleep"
      row "Log out" "power" system-log-out "Log out"
      row "Restart" "power" system-reboot "Restart"
      row "Shut down" "power" system-shutdown "Shut down"

      if active=$(${busctl} get-property ${profile} 2> /dev/null); then
        mode() { # name, icon, profile
          case "$active" in *"\"$3\"") hint="power mode, on now" ;; *) hint="power mode" ;; esac
          row "$1" "$hint" "$2" "profile|$3|$1|$2"
        }
        mode "Battery saver" battery-profile-powersave power-saver
        mode "Balanced" battery-profile-balanced balanced
        mode "Performance" battery-profile-performance performance
      fi
      exit
    fi
    case "$ROFI_INFO" in
      "profile|"*)
        IFS="|" read -r _ profile name icon <<< "$ROFI_INFO"
        detach ${profileRun} "$profile" "$name" "$icon"
        ;;
      *) detach ${powerRun} "$ROFI_INFO" ;;
    esac
  '';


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
      children: [ textbox-icon, entry, overlay, num-filtered-rows ];
    }
    /* "Go to…", while the leader key waits for a letter. */
    overlay { expand: false; padding: 0px 10px; text-color: #5df1fc; vertical-align: 0.5; }
    textbox-icon {
      expand: false;
      str: "󰍉";
      font: "Symbols Nerd Font 15";
      text-color: #5df1fc;
      vertical-align: 0.5;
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

    message { border-radius: 12px; background-color: #ffffff0f; }
    /* Padding here rather than on the message, or wrapped text loses its last line. */
    textbox { padding: 10px 16px; }
    error-message { padding: 8px 2px; }

    listview { lines: 8; columns: 1; spacing: 3px; fixed-height: true; scrollbar: false; cycle: true; }
    element { children: [ element-icon, element-text, element-index ]; padding: 8px 12px; spacing: 14px; border-radius: 11px; cursor: pointer; }
    element selected { background-image: linear-gradient(to right, #d3214ccc, #aa1091b3, #1f3baab3, #09b6fea6); }
    element-icon { size: 28px; cursor: inherit; }
    element-index { width: 1em; text-color: @faint; vertical-align: 0.5; }
    element-text { vertical-align: 0.5; cursor: inherit; highlight: bold #5df1fc; }
    element-text selected { highlight: bold underline #ffffff; }

    mode-switcher { spacing: 6px; }
    button { padding: 7px; border-radius: 9px; text-color: @soft; font: "Inter SemiBold 10"; cursor: pointer; }
    button selected { background-color: #ffffff21; text-color: @text; }
  '';
in
{
  options.djh.launcher = {
    enable = mkEnableOption "themed launcher for apps, windows, tmux sessions, emoji and quick questions to Claude";

    model = mkOption {
      type = types.str;
      default = "sonnet";
      description = "Claude model that answers questions.";
    };

    prompt = mkOption {
      type = types.str;
      default = "You answer questions typed into a desktop launcher on NixOS with Hyprland. Reply with the answer only, in plain text without Markdown or source links, in one to three short sentences. If a command or value is asked for, give just that. Search the web only when the answer depends on recent information.";
      description = "System prompt for those questions.";
    };
  };

  config = mkIf cfg.enable {
    programs.rofi = {
      enable = true;
      # Rofi reads a leading ! as "only this mode", which would swallow bangs.
      package = pkgs.rofi.override {
        # Rofi's fuzzy matching accepts letters scattered anywhere, which finds half of
        # all emoji and turns questions into app launches. Here each letter has to
        # continue the word or start the next one: ffx is Firefox, vsc is Visual
        # Studio Code. An exact piece of a word still matches too.
        #
        # The version is fixed because hms and /etc/nixos build this with different
        # nixpkgs, whose rofi differs, and the patches fit one version.
        rofi-unwrapped = pkgs.rofi-unwrapped.overrideAttrs (old: rec {
          version = "2.1.2";
          src = pkgs.fetchFromGitHub {
            owner = "davatorium";
            repo = "rofi";
            tag = version;
            fetchSubmodules = true;
            hash = "sha256-8WWJ5nUktpFK6w59WvNGOPOcVci7jhn9iprt3UQI22c=";
          };
          patches = (old.patches or [ ]) ++ [ ./launcher-keys.patch ];
          postPatch = (old.postPatch or "") + ''
            substituteInPlace source/modes/combi.c \
              --replace-fail "if (input[0][0] == '!')" "if (FALSE)" \
              --replace-fail "input[0] == '!'" "FALSE"
            substituteInPlace source/helper.c \
              --replace-fail 'g_string_append(str, "(");' 'g_string_append(str, "(?<!\\w)(");' \
              --replace-fail 'g_string_append(str, ".*?(");' 'g_string_append(str, "(?:\\w*?|\\w*\\W+)(");' \
              --replace-fail 'r = fuzzy_to_regex(input);' '{
                gchar *exact = g_regex_escape_string(input, -1);
                gchar *fuzzy = fuzzy_to_regex(input);
                r = g_strdup_printf("(?|(%s)|%s)", exact, fuzzy);
                g_free(exact);
                g_free(fuzzy);
              }'
            # Its own test expects the scattered matches.
            substituteInPlace test/helper-tokenize.c \
              --replace-fail '"nootap nmiest"), TRUE' '"nootap nmiest"), FALSE'
          '';
        });
      };
      plugins = [ pkgs.rofi-emoji ];
      theme = "${theme}";
      settings = {
        modes = "combi,claude:${claudeMode},window,tmux:${tmuxMode},emoji,power:${powerMode}";
        combi-modes = "text:${textMode},drun,window,tmux,power";
        combi-hide-mode-prefix = true;
        # The tabs show these. The last letter is the key that goes there.
        display-combi = "All  ␣";
        display-claude = "Claude  C";
        display-window = "Windows  W";
        display-emoji = "Emoji  E";
        display-tmux = "Sessions  S";
        display-power = "Power  X";

        show-icons = true;
        icon-theme = "Papirus-Dark";
        terminal = kitty;
        drun-display-format = "{name}[  <span size='small' alpha='55%'>{generic}</span>]";
        drun.fallback-icon = "application-x-executable";
        drun-match-fields = "name,generic,keywords";
        window-format = "{t}  <span size='small' alpha='55%'>{c}</span>";

        # Every word typed has to match, in any order. See the patch above for
        # what counts as a match.
        matching = "fuzzy";
        sort = true;
        sorting-method = "fzf-v2";


        # Tab moves between tabs and Ctrl+J/K between rows, so the keys that
        # rofi gives those by default have to be released first.
        kb-element-next = "";
        kb-element-prev = "";
        kb-mode-next = "Tab,Shift+Right,Control+Tab";
        kb-mode-previous = "ISO_Left_Tab,Shift+Left,Control+ISO_Left_Tab";
        kb-remove-to-eol = "";
        kb-accept-entry = "Return,KP_Enter";
        kb-accept-custom = "Control+Return";
        kb-row-down = "Down,Control+n,Control+j";
        kb-row-up = "Up,Control+p,Control+k";
      } // listToAttrs (map (n: nameValuePair "kb-select-${n}" "Control+${n}") (map toString (range 1 8))) // {
        # Released: Hyprland has SUPER+number for workspaces.
        kb-select-9 = "";
        kb-select-10 = "";
      };
    };

    wayland.windowManager.hyprland.settings = {
      layerrule = [
        "blur on, match:namespace rofi"
        "ignore_alpha 0.3, match:namespace rofi"
        "animation popin 92%, match:namespace rofi"
      ];
      bind = [
        "SUPER, space, exec, ${launcher} combi"
        "SUPER, c, exec, ${launcher} claude"
      ];
    };
  };
}
