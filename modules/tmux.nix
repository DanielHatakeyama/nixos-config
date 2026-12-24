{ config, lib, pkgs, ... }:

with lib;

{
  options.djh.tmux = {
    enable = mkEnableOption "Tmux terminal multiplexer configuration";

    terminal = mkOption {
      type = types.str;
      default = "screen-256color";
      description = "Default terminal setting for tmux";
    };

    prefix = mkOption {
      type = types.str;
      default = "C-Space";
      description = "Tmux prefix key";
    };
  };

  config = mkIf config.djh.tmux.enable {
    programs.tmux = {
      enable = true;

      # Basic tmux configuration
      terminal = config.djh.tmux.terminal;
      prefix = config.djh.tmux.prefix;

      # Enable mouse support
      mouse = true;

      # Use vi mode keys
      keyMode = "vi";

      # Custom key bindings from your config
      extraConfig = ''
        # Custom prefix (also set C-a as secondary)
        set -g prefix C-a
        unbind C-b
        
        # Status bar at the top
        set -g status-position top

        # Pane splitting shortcuts
        unbind %
        bind | split-window -h
        
        unbind '"'
        bind - split-window -v
        
        # Config reload
        unbind r
        bind r source-file ~/.config/tmux/tmux.conf
        
        # Pane resizing shortcuts
        bind -r k resize-pane -U 5
        bind -r j resize-pane -D 5
        bind -r l resize-pane -R 5
        bind -r h resize-pane -L 5
        
        # Maximize pane toggle
        bind -r m resize-pane -Z
        
        # Vi mode copy bindings
        bind-key -T copy-mode-vi 'v' send -X begin-selection
        bind-key -T copy-mode-vi 'y' send -X copy-selection
        
        # Don't exit copy mode after dragging with mouse
        unbind -T copy-mode-vi MouseDragEnd1Pane
        
        # Plugin configurations
        set -g @tmux_power_theme 'cyan'
        
        # Disable wrap-around on seamless Vim ⇄ tmux navigation
        unbind -n C-h
        unbind -n C-j
        unbind -n C-k
        unbind -n C-l
        
        # Detect when the current pane is running Vim/Neovim
        set -g @is_vim 'ps -o state=,comm= -t "#{pane_tty}" | grep -iqE "^[^TXZ ]+ +(view|fzf|l?n?vim?x?)(diff)?$"'
        
        # Re-bind the keys with conditional, no-wrap logic
        bind -n C-h if-shell "#{@is_vim}" 'send-keys C-h'  'if -F "#{pane_at_left}"   "" "select-pane -L"'
        bind -n C-j if-shell "#{@is_vim}" 'send-keys C-j'  'if -F "#{pane_at_bottom}" "" "select-pane -D"'
        bind -n C-k if-shell "#{@is_vim}" 'send-keys C-k'  'if -F "#{pane_at_top}"    "" "select-pane -U"'
        bind -n C-l if-shell "#{@is_vim}" 'send-keys C-l'  'if -F "#{pane_at_right}"  "" "select-pane -R"'
      '';

      # Tmux plugins. Order matters: continuum saves by hooking the status bar
      # text, so it has to load AFTER the theme (which replaces that text), and
      # its settings have to be set BEFORE it loads, because it reads them at
      # startup. Both were wrong before, so nothing was being auto-saved.
      plugins = with pkgs.tmuxPlugins; [
        # Navigate between vim and tmux panes with Ctrl-hjkl
        vim-tmux-navigator

        # Theme
        {
          plugin = power-theme;
          extraConfig = ''
            set -g @tmux_power_theme 'cyan'
          '';
        }

        # Saves sessions (windows, panes, directories, scrollback) on demand
        {
          plugin = resurrect;
          extraConfig = ''
            set -g @resurrect-capture-pane-contents 'on'

            # Closing the terminal or logging out detaches the client, so
            # save then too instead of waiting for the next timer tick.
            set-hook -g client-detached 'run-shell "#{@resurrect-save-script-path} quiet"'
          '';
        }

        # Last: saves every 5 minutes, and restores the last save when the
        # tmux server first starts (after a reboot or power loss).
        {
          plugin = continuum;
          extraConfig = ''
            set -g @continuum-restore 'on'
            set -g @continuum-save-interval '5'
          '';
        }
      ];
    };

    # Create a desktop entry for tmux (useful for launching from application menu)
    xdg.desktopEntries.tmux = mkIf pkgs.stdenv.hostPlatform.isLinux {
      name = "Tmux";
      comment = "Terminal multiplexer";
      exec = "${pkgs.kitty}/bin/kitty tmux";
      icon = "terminal";
      terminal = false;
      categories = [ "System" "TerminalEmulator" ];
    };
  };
}
