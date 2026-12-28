{ config, lib, pkgs, ... }:

with lib;

# Fuzzy finding across the shell:
#
#   cd <Tab>         pick a directory, with a preview (also `cd foo<Space><Tab>`
#                    to pick from visited directories matching "foo")
#   cdi [query]      pick from visited directories (zoxide)
#   Alt+C            cd into any directory below this one
#   Ctrl+R           search history
#   Ctrl+T           insert file paths into the command line
#   <Tab>            every other completion goes through fzf too
#   rgf [query]      search file contents live, open the match in $EDITOR
#   t [query]        attach to a tmux session, or create one named "query"
#   prefix f         (tmux) jump to any window in any session
#
# Shift+J/K move through every list, except in rgf, where capitals are typed.
let
  cfg = config.djh.fzf;

  bat = getExe pkgs.bat;
  eza = getExe pkgs.eza;
  fd = getExe pkgs.fd;
  fzf = getExe config.programs.fzf.package;
  rg = getExe pkgs.ripgrep;

  previewDir = "${eza} --tree --level=2 --color=always --group-directories-first";
  previewFile = "${bat} --color=always --style=numbers --line-range=:200";

  # fzf-tab hands over completions of every kind, so look at what it is.
  previewPath = pkgs.writeShellScript "fzf-preview-path" ''
    if [ -d "$1" ]; then
      ${previewDir} -- "$1" | head -200
    elif [ -f "$1" ]; then
      ${previewFile} -- "$1"
    fi
  '';

  rgf = pkgs.writeShellScriptBin "rgf" ''
    search="${rg} --column --line-number --no-heading --color=always --smart-case --"
    ${fzf} --ansi --disabled --query "$*" --delimiter : \
      --bind J:put,K:put \
      --prompt "rg> " \
      --bind "start:reload:$search {q} || true" \
      --bind "change:reload:sleep 0.1; $search {q} || true" \
      --preview '${bat} --color=always --style=numbers --highlight-line {2} -- {1}' \
      --preview-window 'up,60%,border-bottom,+{2}+3/3' \
      --bind 'enter:become(''${EDITOR:-nvim} +{2} -- {1})'
  '';

  # Most recently used session first. A single match attaches straight away;
  # with no match, Enter creates a session with the typed name.
  t = pkgs.writeShellScriptBin "t" ''
    name=$(tmux list-sessions -F '#{session_last_attached} #{session_name}' 2>/dev/null \
      | sort -rn | cut -d' ' -f2- \
      | ${fzf} --query "$*" --select-1 --print-query --prompt 'session> ' \
          --preview 'tmux capture-pane -ept {}:' --preview-window 'down,60%' \
      | tail -1)
    [ -n "$name" ] || exit 0
    tmux has-session -t "=$name" 2>/dev/null || tmux new-session -d -s "$name" || exit
    if [ -n "$TMUX" ]; then
      exec tmux switch-client -t "=$name"
    else
      exec tmux attach-session -t "=$name"
    fi
  '';

  tmuxJump = pkgs.writeShellScript "tmux-jump" ''
    target=$(tmux list-windows -a \
        -F '#{session_name}:#{window_index}	#{window_name}	#{pane_current_path}' \
      | ${fzf} --height 100% --delimiter '\t' --prompt 'window> ' \
          --preview 'tmux capture-pane -ept {1}' --preview-window 'down,60%' \
      | cut -f1)
    [ -z "$target" ] || tmux switch-client -t "$target"
  '';
in
{
  options.djh.fzf = {
    enable = mkEnableOption "fzf throughout the shell";
  };

  config = mkIf cfg.enable {
    home.packages = [ rgf t ];

    programs.fzf = {
      enable = true;
      enableZshIntegration = true;

      # fd respects .gitignore, which keeps build output out of the results.
      defaultCommand = "${fd} --type f --hidden --exclude .git";
      fileWidget.command = "${fd} --hidden --exclude .git";
      fileWidget.options = [ "--preview '${previewPath} {}'" ];
      changeDirWidget.command = "${fd} --type d --hidden --exclude .git";
      changeDirWidget.options = [ "--preview '${previewPath} {}'" ];
      # Long commands are cut off in the list; ? shows the whole one.
      historyWidget.options = [
        "--preview 'echo {2..}'"
        "--preview-window down,3,wrap,hidden"
        "--bind '?:toggle-preview'"
      ];

      defaultOptions = [
        "--height 60%"
        "--layout reverse"
        "--border rounded"
        "--info inline-right"
        # Lowercase still finds capitals, so these two are free for moving.
        "--bind J:down,K:up"
      ];

      # The desktop palette: crimson and magenta blended with electric blue.
      colors = {
        "bg+" = "#1f2a4d";
        "fg+" = "#ffffff";
        hl = "#09b6fe";
        "hl+" = "#5df1fc";
        prompt = "#d3214c";
        pointer = "#d3214c";
        marker = "#aa1091";
        spinner = "#aa1091";
        info = "#7f8fc9";
        header = "#7f8fc9";
        border = "#1f3baa";
      };
    };

    programs.zsh = {
      shellAliases.cdi = "zi";

      # Order 900: after oh-my-zsh (800) has run compinit, and before the fzf
      # integration (910), which keeps the existing Tab binding as its fallback.
      # That way both `**<Tab>` and fzf-tab work.
      initContent = mkOrder 900 ''
        source ${pkgs.zsh-fzf-tab}/share/fzf-tab/fzf-tab.plugin.zsh

        # fzf-tab draws the menu, so zsh must not.
        zstyle ':completion:*' menu no
        zstyle ':completion:*:descriptions' format '[%d]'
        zstyle ':completion:*' list-colors ''${(s.:.)LS_COLORS}
        # Keep git's own order: recent branches first.
        zstyle ':completion:*:git-checkout:*' sort false

        zstyle ':fzf-tab:*' use-fzf-default-opts yes
        zstyle ':fzf-tab:*' switch-group '<' '>'
        # Room for the border and the preview, even with few matches.
        zstyle ':fzf-tab:*' fzf-min-height 18
        zstyle ':fzf-tab:complete:*:*' fzf-preview '${previewPath} "$realpath"'
      '';
    };

    programs.tmux.extraConfig = ''
      # Fuzzy-jump to any window in any session
      bind f display-popup -E -w 80% -h 80% ${tmuxJump}
    '';
  };
}
