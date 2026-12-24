{ config, lib, pkgs, ... }:


# FUTURE: Replace the inline Lua strings in this module with a standalone Neovim
# config directory (e.g. config/nvim/) tracked in this repo and managed via
# home.file symlinks. That allows editing Neovim config directly without running
# home-manager switch, and keeps the Lua separate from the Nix module system.

with lib;

{
  options.djh.neovim = {
    enable = mkEnableOption "Neovim configuration with LazyVim";

    font = {
      size = mkOption {
        type = types.int;
        default = 12;
        description = "Font size for Neovim GUI clients";
      };
    };
  };

  config = mkIf config.djh.neovim.enable {
    # Install required tools and dependencies
    home.packages = with pkgs; [
      nodejs

      # Tree-sitter CLI for installing parsers
      tree-sitter

      # X11 clipboard support
      xclip
    ];

    # Configure neovim through home-manager
    programs.neovim = {
      # Kept as they were: the defaults flip to false in newer Home Manager. Nothing
      # here installs a plugin that needs either, so dropping them later is safe.
      withPython3 = true;
      withRuby = true;
      enable = true;
      defaultEditor = true;
      viAlias = true;
      vimAlias = true;
      vimdiffAlias = true;

      # Every language server, formatter and linter Neovim uses. They come from
      # Nix because Mason's prebuilt binaries cannot run on NixOS. To add a
      # language: add its extra to lazy.lua below and its tools here. These sit
      # at the end of Neovim's PATH, so a project's own dev shell wins.
      extraPackages = with pkgs; [
        # Lua
        lua-language-server
        stylua
        # Nix (nixpkgs-fmt is also what this repo's commit check enforces)
        nixd
        nixpkgs-fmt
        statix
        # Markdown
        marksman
        markdownlint-cli2
        # Shell (bash-language-server reports shellcheck's findings itself)
        bash-language-server
        shellcheck
        shfmt
        # Python: pyright for types, ruff for linting and formatting
        pyright
        ruff
        # JSON, YAML, TOML
        vscode-langservers-extracted
        yaml-language-server
        taplo
      ];
    };

    # Set neovim as default editor
    home.sessionVariables = {
      EDITOR = "nvim";
      VISUAL = "nvim";
    };

    programs.neovim.initLua = ''
      -- Ensure proper integration with system clipboard
      vim.opt.clipboard = 'unnamedplus'

      -- Terminal colors and compatibility
      vim.opt.termguicolors = true

      -- Set font size if in a GUI
      if vim.g.neovide then
        vim.opt.guifont = "FiraCode Nerd Font:h${toString config.djh.neovim.font.size}"
      end

      -- Kitty terminal specific optimizations
      if vim.env.TERM == "xterm-kitty" then
        vim.opt.termguicolors = true
        -- Kitty supports undercurl
        vim.g.terminal_color_0 = "#1e1e2e"
        vim.g.terminal_color_8 = "#585b70"
      end

      -- bootstrap lazy.nvim, LazyVim and your plugins
      require("config.lazy")
    '';

    home.file.".config/nvim/lua/config/lazy.lua".text = ''
      local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
      if not (vim.uv or vim.loop).fs_stat(lazypath) then
        local lazyrepo = "https://github.com/folke/lazy.nvim.git"
        local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
        if vim.v.shell_error ~= 0 then
          vim.api.nvim_echo({
            { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
            { out, "WarningMsg" },
            { "\nPress any key to exit..." },
          }, true, {})
          vim.fn.getchar()
          os.exit(1)
        end
      end
      vim.opt.rtp:prepend(lazypath)

      require("lazy").setup({
        spec = {
          -- add LazyVim and import its plugins
          { "LazyVim/LazyVim", import = "lazyvim.plugins" },
          -- language extras: these must stay between LazyVim and your plugins.
          -- Importing one from a file in lua/plugins triggers LazyVim's
          -- "order of your lazy.nvim imports is incorrect" warning.
          { import = "lazyvim.plugins.extras.lang.json" },
          { import = "lazyvim.plugins.extras.lang.markdown" },
          { import = "lazyvim.plugins.extras.lang.nix" },
          { import = "lazyvim.plugins.extras.lang.python" },
          { import = "lazyvim.plugins.extras.lang.toml" },
          { import = "lazyvim.plugins.extras.lang.yaml" },
          -- import your plugins
          { import = "plugins" },
        },
        defaults = {
          -- By default, only LazyVim plugins will be lazy-loaded. Your custom plugins will load during startup.
          -- If you know what you're doing, you can set this to `true` to have all your custom plugins lazy-loaded by default.
          lazy = false,
          -- It's recommended to leave version=false for now, since a lot the plugin that support versioning,
          -- have outdated releases, which may break your Neovim install.
          version = false, -- always use the latest git commit
        },
        install = { colorscheme = { "tokyonight", "habamax" } },
        checker = { enabled = true }, -- automatically check for plugin updates
        performance = {
          rtp = {
            -- disable some rtp plugins
            disabled_plugins = {
              "gzip",
              "tarPlugin",
              "tohtml",
              "tutor",
              "zipPlugin",
            },
          },
        },
      })
    '';

    home.file.".config/nvim/lua/config/autocmds.lua".text = ''
      -- Autocmds are automatically loaded on the VeryLazy event
      -- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
      -- Add any additional autocmds here
    '';

    home.file.".config/nvim/lua/config/keymaps.lua".text = ''
      -- Keymaps are automatically loaded on the VeryLazy event
      -- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
      -- Add any additional keymaps here
      
      -- Disable LazyVim's line move keybindings (Escape+j/k) to avoid accidental triggers
      local map = vim.keymap.set
      map("n", "<Esc>j", "<Nop>", { noremap = true, silent = true, desc = "Disabled (was move line down)" })
      map("n", "<Esc>k", "<Nop>", { noremap = true, silent = true, desc = "Disabled (was move line up)" })

      -- Disable LazyVim's move-line keymaps (Alt-j / Alt-k)
      vim.keymap.del({ "n", "i", "v" }, "<A-j>")
      vim.keymap.del({ "n", "i", "v" }, "<A-k>")

      -- Some terminals report Alt as Meta
      pcall(vim.keymap.del, { "n", "i", "v" }, "<M-j>")
      pcall(vim.keymap.del, { "n", "i", "v" }, "<M-k>")
    '';

    home.file.".config/nvim/lua/config/options.lua".text = ''
      -- Options are automatically loaded before lazy.nvim startup
      -- Default options that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/options.lua
      
      -- Terminal color support
      vim.opt.termguicolors = true
      
      -- Better color support for tmux and kitty
      if vim.env.TERM == "xterm-kitty" or vim.env.TERM == "screen-256color" then
        vim.opt.termguicolors = true
      end
      
      -- No background overrides here: the colorscheme is transparent, so the
      -- terminal's translucent background shows through.
      
      -- Add any additional options here
    '';

    home.file.".config/nvim/lua/plugins/colorscheme.lua".text = ''
      -- Colorscheme configuration
      return {
        -- Tokyo Night colorscheme (LazyVim default, works great with terminals)
        {
          "folke/tokyonight.nvim",
          lazy = false,
          priority = 1000,
          opts = {
            style = "night", -- night, storm, day, moon
            transparent = true, -- Show the terminal's translucent background
            terminal_colors = true,
            styles = {
              comments = { italic = true },
              keywords = { italic = true },
              functions = {},
              variables = {},
              -- Sidebars and popups share the same backing
              sidebars = "transparent",
              floats = "transparent",
            },
          },
        },
        
        -- Catppuccin (another excellent option)
        {
          "catppuccin/nvim",
          name = "catppuccin",
          opts = {
            flavour = "mocha", -- latte, frappe, macchiato, mocha
            background = {
              light = "latte",
              dark = "mocha",
            },
            transparent_background = true,
            terminal_colors = true,
            integrations = {
              cmp = true,
              gitsigns = true,
              nvimtree = true,
              telescope = true,
              treesitter = true,
            },
          },
        },
        
        -- Configure LazyVim to use Tokyo Night
        {
          "LazyVim/LazyVim",
          opts = {
            colorscheme = "tokyonight-night",
          },
        },
      }
    '';

    home.file.".config/nvim/lua/plugins/ui.lua".text = ''
      -- UI enhancements for better color and terminal support
      return {
        -- Better terminal integration
        {
          "akinsho/toggleterm.nvim",
          opts = {
            direction = "float",
            float_opts = {
              border = "curved",
            },
          },
        },
        
        -- Status line with better color support
        {
          "nvim-lualine/lualine.nvim",
          opts = function(_, opts)
            opts.options = opts.options or {}
            opts.options.theme = "tokyonight"
          end,
        },
      }
    '';

    # Tree-sitter configuration for syntax highlighting and parsing
    home.file.".config/nvim/lua/plugins/treesitter.lua".text = ''
      -- Tree-sitter configuration - use LazyVim defaults with our customizations
      return {
        {
          "nvim-treesitter/nvim-treesitter",
          opts = {
            ensure_installed = {
              "bash",
              "c",
              "diff",
              "html",
              "javascript",
              "jsdoc",
              "json",
              "jsonc",
              "lua",
              "luadoc",
              "luap",
              "markdown",
              "markdown_inline",
              "python",
              "query",
              "regex",
              "rust",
              "toml",
              "tsx",
              "typescript",
              "vimdoc",
              "xml",
              "yaml",
            },
          },
        },
      }
    '';

    # Rust-specific tools and documentation
    home.file.".config/nvim/lua/plugins/rust.lua".text = ''
      return {
        -- Rustaceanvim provides better Rust integration with rust-analyzer
        {
          "mrcjkb/rustaceanvim",
          version = "^4",
          lazy = false,
          ft = { "rust" },
          init = function()
            -- Enable inlay hints by default
            vim.g.rustaceanvim = {
              inlay_hints = {
                highlight = "NonText",
              },
              tools = {
                hover_actions = {
                  auto_jump = false,
                },
              },
              server = {
                on_attach = function(client, bufnr)
                  -- Enable code lens
                  vim.keymap.set("n", "<leader>rr", function()
                    vim.cmd.RustLsp("runnables")
                  end, { silent = true, buffer = bufnr, desc = "Rust runnables" })
                  
                  -- Expand macros
                  vim.keymap.set("n", "<leader>rm", function()
                    vim.cmd.RustLsp("expandMacro")
                  end, { silent = true, buffer = bufnr, desc = "Expand macro" })
                  
                  -- Show type hint
                  vim.keymap.set("n", "K", function()
                    vim.cmd.RustLsp("hover", "Actions")
                  end, { silent = true, buffer = bufnr, desc = "Rust docs/hover" })
                end,
              },
            }
          end,
        },

        -- Docs.rs viewer - lookup crate documentation
        {
          "lbrayner/vim-rzip",
          lazy = false,
        },

        -- Better docs navigation
        {
          "folke/which-key.nvim",
          opts = {
            spec = {
              { "<leader>r", group = "Rust", icon = "🦀" },
            },
          },
        },
      }
    '';

    # Obsidian integration for note-taking
    home.file.".config/nvim/lua/plugins/obsidian.lua".text = ''
      return {
        -- Maintained fork; epwalsh/obsidian.nvim stopped in 2024 and supports
        -- neither blink.cmp nor the snacks picker that LazyVim uses.
        "obsidian-nvim/obsidian.nvim",
        version = "*", -- latest release
        ft = "markdown", -- load with the note, so it attaches to the first one opened
        opts = {
          legacy_commands = false,
          workspaces = {
            {
              name = "vault",
              path = "~/vault",
            },
          },
          picker = { name = "snacks.picker" },
          -- Leave notes as written: no automatic frontmatter on save
          frontmatter = { enabled = false },
          -- render-markdown.nvim already draws markdown
          ui = { enable = false },
        },
        keys = {
          { "go", "<cmd>Obsidian follow_link<CR>", ft = "markdown", desc = "Follow Obsidian link" },
          { "gb", "<cmd>Obsidian backlinks<CR>", ft = "markdown", desc = "View backlinks" },
        },
      }
    '';

    # Tmux navigator integration
    home.file.".config/nvim/lua/plugins/tmux.lua".text = ''
      return {
        "christoomey/vim-tmux-navigator",
        lazy = false,
        priority = 1001,
        init = function()
          -- Disable default mappings and handle zoomed panes correctly
          vim.g.tmux_navigator_disable_when_zoomed = 1
          vim.g.tmux_navigator_no_mappings = 1
          vim.g.tmux_navigator_no_wrap = 1
        end,
        config = function()
          -- Define a helper to (re)apply our keymaps
          local function apply_tmux_navigator_keymaps()
            local map_opts = { silent = true }
            vim.keymap.set({ "n", "t" }, "<C-h>", "<cmd>TmuxNavigateLeft<CR>", vim.tbl_extend("keep", map_opts, { desc = "Navigate Left" }))
            vim.keymap.set({ "n", "t" }, "<C-j>", "<cmd>TmuxNavigateDown<CR>", vim.tbl_extend("keep", map_opts, { desc = "Navigate Down" }))
            vim.keymap.set({ "n", "t" }, "<C-k>", "<cmd>TmuxNavigateUp<CR>", vim.tbl_extend("keep", map_opts, { desc = "Navigate Up" }))
            vim.keymap.set({ "n", "t" }, "<C-l>", "<cmd>TmuxNavigateRight<CR>", vim.tbl_extend("keep", map_opts, { desc = "Navigate Right" }))
            vim.keymap.set({ "n", "t" }, "<C-\\>", "<cmd>TmuxNavigatePrevious<CR>", vim.tbl_extend("keep", map_opts, { desc = "Navigate Previous" }))
          end

          -- Apply keymaps immediately
          apply_tmux_navigator_keymaps()

          -- Re-apply after VeryLazy event to ensure our mappings win
          vim.api.nvim_create_autocmd("User", {
            pattern = "VeryLazy",
            once = true,
            callback = apply_tmux_navigator_keymaps,
          })
        end,
      }
    '';

    # Additional useful plugins
    home.file.".config/nvim/lua/plugins/extras.lua".text = ''
      return {
        -- Enhanced word motions
        {
          "chrisgrieser/nvim-spider",
          lazy = true,
          keys = {
            { "w", "<cmd>lua require('spider').motion('w')<CR>", mode = { "n", "o", "x" }, desc = "Spider-w" },
            { "e", "<cmd>lua require('spider').motion('e')<CR>", mode = { "n", "o", "x" }, desc = "Spider-e" },
            { "b", "<cmd>lua require('spider').motion('b')<CR>", mode = { "n", "o", "x" }, desc = "Spider-b" },
          },
        },
        
        -- Undotree
        {
          "jiaoshijie/undotree",
          dependencies = "nvim-lua/plenary.nvim",
          config = true,
          keys = {
            { "<leader>u", "<cmd>lua require('undotree').toggle()<cr>", desc = "Toggle Undotree" },
          },
        },
      }
    '';

    # Language servers, formatters and linters. The programs themselves are in
    # programs.neovim.extraPackages above.
    home.file.".config/nvim/lua/plugins/lsp.lua".text = ''
      return {
        -- Mason downloads generic Linux binaries, which NixOS cannot run
        { "mason-org/mason.nvim", enabled = false },
        { "mason-org/mason-lspconfig.nvim", enabled = false },

        {
          "neovim/nvim-lspconfig",
          opts = {
            servers = {
              bashls = {},
              -- one Nix server, not two: nixd also knows NixOS options
              nil_ls = { enabled = false },
              nixd = {},
            },
          },
        },

        {
          "stevearc/conform.nvim",
          opts = {
            formatters_by_ft = {
              nix = { "nixpkgs_fmt" },
            },
          },
        },
      }
    '';

    # Create a desktop entry for GUI neovim clients
    xdg.desktopEntries.nvim = mkIf pkgs.stdenv.hostPlatform.isLinux {
      name = "Neovim";
      comment = "Edit text files";
      exec = "nvim %F";
      icon = "nvim";
      terminal = true;
      categories = [ "Utility" "TextEditor" ];
      mimeType = [
        "text/english"
        "text/plain"
        "text/x-makefile"
        "text/x-c++hdr"
        "text/x-c++src"
        "text/x-chdr"
        "text/x-csrc"
        "text/x-java"
        "text/x-moc"
        "text/x-pascal"
        "text/x-tcl"
        "text/x-tex"
        "application/x-shellscript"
        "text/x-c"
        "text/x-c++"
      ];
    };
  };
}
