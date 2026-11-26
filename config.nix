{
  pkgs,
  lib,
  tree-sitter-pico8,
  pico8-ls,
  devenvTasks,
  orgShortcuts,
  ...
}:
let
  activeTheme = import ./assets/themes/snow.nix;
  # How much to pale the accent colors (0.0 = untouched, 1.0 = fully white)
  # snow is already a pale palette, so accents are left untouched
  paleStrength = 0.0;
  # How much to pale the UI/gray colors (line numbers, cursorline, neo-tree, text)
  uiPaleStrength = 0.0;
  withHash = hex: "#${hex}";
  # Pull the dag helper from nvf's library structure
  inherit (lib.nvim.dag) entryAfter entryBefore;

  # Make a #hex color whiter by blending each channel toward white.
  paleHex =
    strength: hex:
    let
      hexToInt =
        hex:
        let
          digitValue =
            d:
            let
              ord = lib.strings.charToInt d;
            in
            if ord >= 48 && ord <= 57 then
              ord - 48
            else if ord >= 65 && ord <= 70 then
              ord - 55
            else if ord >= 97 && ord <= 102 then
              ord - 87
            else
              throw "invalid hex digit '${d}'";
        in
        builtins.foldl' (acc: d: acc * 16 + digitValue d) 0 (lib.stringToCharacters hex);
      chanToHex =
        v:
        let
          new = builtins.floor (hexToInt v * (1.0 - strength) + 255.0 * strength + 0.5);
          v_ = lib.toHexString new;
        in
        if lib.strings.stringLength v_ == 1 then "0${v_}" else v_;
    in
    withHash (
      chanToHex (lib.substring 0 2 hex)
      + chanToHex (lib.substring 2 2 hex)
      + chanToHex (lib.substring 4 2 hex)
    );
in
{
  config.vim = {
    viAlias = false;
    vimAlias = true;

    globals = {
      mapleader = " ";
    };

    clipboard = {
      enable = true;
      registers = "unnamedplus";
      providers = {
        wl-copy.enable = true;
        xclip.enable = true;
      };
    };

    opts = {
      number = true;
      shiftwidth = 2;
      tabstop = 2;

      foldmethod = "indent";
      foldlevel = 99;
      foldlevelstart = 99;
    };

    diagnostics.config = {
      virtual_text = false;
      virtual_lines = false;
      signs = true;
      underline = true;
      update_in_insert = true;
      severity_sort = true;
    };

    theme = {
      enable = true;
      transparent = false;
      name = "base16";
      base16-colors = {
        base00 = withHash activeTheme.base00;
        base01 = paleHex uiPaleStrength activeTheme.base01;
        base02 = paleHex uiPaleStrength activeTheme.base02;
        base03 = paleHex uiPaleStrength activeTheme.base03;
        base04 = paleHex uiPaleStrength activeTheme.base04;
        base05 = paleHex uiPaleStrength activeTheme.base05;
        base06 = paleHex uiPaleStrength activeTheme.base06;
        base07 = paleHex uiPaleStrength activeTheme.base07;
        base08 = paleHex paleStrength activeTheme.base08;
        base09 = paleHex paleStrength activeTheme.base09;
        base0A = paleHex paleStrength activeTheme.base0A;
        base0B = paleHex paleStrength activeTheme.base0B;
        base0C = paleHex paleStrength activeTheme.base0C;
        base0D = paleHex paleStrength activeTheme.base0D;
        base0E = paleHex paleStrength activeTheme.base0E;
        base0F = paleHex paleStrength activeTheme.base0F;
      };
    };

    # luaConfigRC.kittyToggle = entryAfter [ "theme" ] ''
    #   -- Automatically set Kitty background opaque on enter, and transparent on leave
    #   vim.api.nvim_create_autocmd("VimEnter", {
    #     callback = function()
    #       vim.fn.system("kitten @ set-background-opacity 1.0 &")
    #     end,
    #   })
    #
    #   vim.api.nvim_create_autocmd("VimLeavePre", {
    #     callback = function()
    #       -- Change 0.85 to whatever your usual transparent opacity level is
    #       vim.fn.system("kitten @ set-background-opacity 0.85 &")
    #     end,
    #   })
    # '';

    languages = {
      enableFormat = true;
      enableTreesitter = true;
      enableExtraDiagnostics = true;
      bash.enable = true;
      clang.enable = true;
      cmake.enable = true;
      css.enable = true;
      dart.enable = true;
      go.enable = true;
      html.enable = true;
      json.enable = true;
      lua.enable = true;
      markdown.enable = true;
      nix = {
        enable = true;
        format.type = [ "nixfmt" ];
      };
      odin.enable = true;
      php = {
        enable = true;
        lsp.servers = [ "intelephense" ];
      };
      qml.enable = true;
      rust.enable = true;
      toml.enable = true;
      tsx.enable = true;
      typescript.enable = true;
      yaml.enable = true;
    };

    # -------------------------------------------------------------------------
    # PICO-8
    # -------------------------------------------------------------------------
    # PICO-8 cartridges are .p8 files: Lua in the PICO-8 dialect, with the
    # gfx/map/sfx/music sections as hex blobs after the code.
    #
    # Neither the treesitter grammar nor the language server is in nixpkgs,
    # so both are built from source in this flake and handed in through
    # extraSpecialArgs (see flake.nix).
    #
    # The workflow this enables:
    #   * edit the .p8 in nvim, save with <C-s>
    #   * in the PICO-8 window press CTRL-R to reload the cart from disk
    #     (PICO-8 only reloads when it has no unsaved changes of its own)
    #
    # Projects live in ~/Projects/pico-8 - see its devenv.nix for the launch
    # shortcuts (devenv shell pico8 / pico8-run <cart>).
    # -------------------------------------------------------------------------

    # The filetype is called "pico-8" (not "pico8") because the language
    # server uses the filetype as the LSP languageId, and its formatter
    # only accepts "pico-8" and "pico-8-lua". With any other name the
    # server refuses to format and `documentFormatting` comes back empty.
    filetype.extension.p8 = "pico-8";

    # A .lua file is PICO-8 code when it lives in a PICO-8 project, i.e. a
    # directory that holds a .p8 cart. Such files get the "pico-8-lua"
    # filetype, which is the other languageId the server understands.
    # Everything else stays plain Lua.
    #
    # pico8_project_dir() is the single source of truth for "which project is
    # this file in" - it is used here AND for the LSP root_dir below, so the
    # filetype and the workspace can never disagree.
    filetype.extension.lua = lib.generators.mkLuaInline ''
      function(path, bufnr)
        if pico8_project_dir(path) then return "pico-8-lua" end
        return "lua"
      end
    '';

    treesitter = {
      # The grammar ships its own queries (highlights.scm), so nothing else
      # is needed for the colours.
      grammars = [ tree-sitter-pico8 ];

      # The cartridge grammar covers the whole .p8 file - the header, the
      # __lua__ section and the hex sections after it.
      filetypeMappings.pico8 = [ "pico-8" ];

      # The included .lua files are plain Lua source, so they use the
      # regular Lua parser rather than the cartridge one.
      filetypeMappings.lua = [ "pico-8-lua" ];
    };

    lsp.servers.pico8_ls = {
      cmd = [ "${pico8-ls}/bin/pico8-ls" ];
      # Both languageIds the server understands: the cartridge and the
      # included Lua files.
      filetypes = [
        "pico-8"
        "pico-8-lua"
      ];
      # The server builds its project tree from the workspace folders it is
      # given, and Neovim derives those from root_dir. So root_dir has to
      # point at the directory holding the cart.
      #
      # root_markers cannot do this: nvim matches those against file NAMES
      # (".git", "package.json"), not globs, so a "*.p8" marker never
      # matches and the client ends up with no workspace folder at all.
      # Without one the server never scans the project, so completions and
      # cross-file navigation come back empty.
      root_dir = lib.generators.mkLuaInline ''
        function(bufnr, on_dir)
          local name = vim.api.nvim_buf_get_name(bufnr)
          if name == "" then return end
          on_dir(pico8_project_dir(name) or vim.fs.dirname(name))
        end
      '';
    };

    lsp = {
      enable = true;
      trouble.enable = true;
      servers = {
        clangd = {
          cmd = lib.mkForce [
            "clangd"
            "--background-index"
            "--clang-tidy"
            "--header-insertion=iwyu"
            "--completion-style=detailed"
            "--function-arg-placeholders"
            "--fallback-style=llvm"
          ];
        };
        tailwindcss = {
          cmd = lib.mkForce [
            "tailwindcss-language-server"
            "--stdio"
          ];
          filetypes = [
            "html"
            "css"
            "javascript"
            "typescript"
            "javascriptreact"
            "typescriptreact"
          ];
        };
        # qmlls only emits import completions (e.g. `Quickshell.Wayland`) when
        # it knows a workspace root on startup. The default marker is only
        # ".git", so in quickshell projects that aren't git repos the client
        # attaches with no root at all and import completions come back empty.
        # Quickshell itself drops a .qmlls.ini (or a symlink to its vfs one) in
        # every project root, so it is the natural marker here.
        qmlls = {
          root_markers = lib.mkForce [
            ".qmlls.ini"
            ".git"
          ];
        };
        intelephense = {
          cmd = lib.mkForce [
            "intelephense"
            "--stdio"
          ];
          filetypes = lib.mkForce [ "php" ];
          # monorepo: Laravel lives in web/ — expose vendor and stubs
          settings = {
            "intelephense.environment.phpVersion" = "8.2.0";
            "intelephense.environment.includePaths" = [ "web/vendor" ];
            "intelephense.files.maxSize" = 5000000;
            "intelephense.stubs" = [
              "apache"
              "bcmath"
              "bz2"
              "calendar"
              "com_dotnet"
              "Core"
              "ctype"
              "curl"
              "date"
              "dom"
              "exif"
              "fileinfo"
              "filter"
              "fpm"
              "ftp"
              "gd"
              "gettext"
              "gmp"
              "hash"
              "iconv"
              "imap"
              "interbase"
              "intl"
              "json"
              "ldap"
              "libxml"
              "mbstring"
              "meta"
              "mysqli"
              "oci8"
              "odbc"
              "openssl"
              "pcntl"
              "pcre"
              "PDO"
              "pdo_ibm"
              "pdo_mysql"
              "pdo_pgsql"
              "pdo_sqlite"
              "pgsql"
              "Phar"
              "posix"
              "pspell"
              "random"
              "readline"
              "Reflection"
              "session"
              "shmop"
              "SimpleXML"
              "soap"
              "sockets"
              "sodium"
              "SPL"
              "sqlite3"
              "standard"
              "superglobal"
              "sysvmsg"
              "sysvsem"
              "sysvshm"
              "tidy"
              "tokenizer"
              "xml"
              "xmlreader"
              "xmlrpc"
              "xmlwriter"
              "Zend OPcache"
              "zip"
              "zlib"
              "laravel"
              "carbon"
            ];
          };
        };
        phpactor = {
          enable = false;
        };
        nil.root_markers = lib.mkForce [
          ".git"
          "flake.nix"
        ];
        typescript-language-server = {
          enable = true;
          cmd = lib.mkForce [
            "typescript-language-server"
            "--stdio"
          ];
          filetypes = lib.mkForce [
            "typescript"
            "javascript"
            "typescriptreact"
            "javascriptreact"
          ];
          root_markers = lib.mkForce [
            ".git"
            "tsconfig.json"
            "package.json"
          ];
        };
        ols = {
          enable = true;
          cmd = lib.mkForce [
            "${pkgs.ols}/bin/ols"
            "--odin-root"
            "${pkgs.odin}/share"
          ];
          filetypes = [ "odin" ];
          root_markers = lib.mkForce [
            "ols.json"
            ".git"
          ];
        };
      };
    };

    visuals = {
      nvim-web-devicons.enable = true;
      indent-blankline.enable = true;
    };

    statusline.lualine = {
      enable = true;
      setupOpts.options.theme = "auto";
    };

    filetree.neo-tree = {
      enable = true;
      setupOpts = {
        window.position = "right";
        enable_git_status = true;
        filtered_items = {
          visible = true;
          hide_dotfiles = false;
          hide_gitignore = true;
        };
      };
    };

    autocomplete.nvim-cmp = {
      enable = true;
      sources = {
        buffer = "[Buffer]";
        path = "[Path]";
      };
      sourcePlugins = [
        "cmp-nvim-lsp"
        "cmp-buffer"
        "cmp-path"
        "cmp-luasnip"
      ];
      mappings = {
        next = "<C-j>";
        previous = "<C-k>";
        scrollDocsUp = "<C-b>";
        scrollDocsDown = "<C-f>";
        complete = "<C-Space>";
        close = "<C-e>";
        confirm = "<CR>";
      };
      setupOpts.completion.completeopt = "menu,menuone,noinsert";
    };

    snippets.luasnip.enable = true;
    git = {
      enable = true;
      gitsigns.enable = true;
    };

    terminal.toggleterm = {
      enable = true;
    };

    autopairs.nvim-autopairs.enable = true;
    comments.comment-nvim.enable = true;

    utility = {
      surround.enable = true;
      motion.flash-nvim.enable = true;

      images.image-nvim = {
        enable = true;
        setupOpts.backend = "kitty";
      };
    };

    telescope = {
      enable = true;
      setupOpts.defaults = {
        path_display = [ "smart" ];
        # Telescope opens its prompt in insert mode but binds <C-j> to a no-op
        # (so you can't insert newlines) and <C-k> to preview-scroll-right, so
        # navigating results required <Esc> first. Map the familiar pair to
        # selection movement in both modes; the rest of the defaults
        # (<C-n>/<C-p>, arrows, <Tab>/<S-Tab>, <CR>, ...) still apply because
        # telescope applies these per-key on top of its defaults.
        # NOTE: this takes over <C-k> from preview_scrolling_right in both
        # modes; horizontal preview scroll is deliberately left unmapped.
        mappings = {
          i = {
            "<C-j>" = "move_selection_next";
            "<C-k>" = "move_selection_previous";
          };
          n = {
            "<C-j>" = "move_selection_next";
            "<C-k>" = "move_selection_previous";
          };
        };
      };
      extensions = [
        {
          name = "fzf";
          packages = [ pkgs.vimPlugins.telescope-fzf-native-nvim ];
          setup = {
            fzf = {
              fuzzy = true;
            };
          };
        }
        {
          name = "ui-select";
          packages = [ pkgs.vimPlugins.telescope-ui-select-nvim ];
        }
      ];
    };

    # Org mode: one global agenda/inbox plus a notes file per project.
    notes.orgmode = {
      enable = true;
      setupOpts = {
        org_agenda_files = [ "~/Documents/org/**/*.org" ];
        org_default_notes_file = "~/Documents/org/inbox.org";
        # Shortcuts: g/G = global inbox, p/P = current project's NOTES.org.
        # Uppercase variants prompt for a date and set SCHEDULED, so they
        # show up on the agenda calendar.
        org_capture_templates = {
          g = {
            description = "Global note";
            template = "* TODO %?\n  %u\n  %a";
            target = "~/Documents/org/inbox.org";
          };
          G = {
            description = "Global calendar note (prompt for date)";
            template = "* TODO %?\nSCHEDULED: %^t\n  %u\n  %a";
            target = "~/Documents/org/inbox.org";
          };
          p = {
            description = "Project note";
            template = "* TODO %?\n  %u\n  %a";
            target = "%(return require('org-shortcuts').project_file())";
          };
          P = {
            description = "Project calendar note (prompt for date)";
            template = "* TODO %?\nSCHEDULED: %^t\n  %u\n  %a";
            target = "%(return require('org-shortcuts').project_file())";
          };
        };
      };
    };

    navigation.harpoon = {
      enable = true;
      # NOTE: defaults for file1/file2 (<C-j>/<C-k>) clash with nvim-cmp
      # navigation, so files are on <leader>1-4 instead.
      mappings = {
        markFile = "<leader>a";
        listMarks = "<C-e>";
        file1 = "<leader>1";
        file2 = "<leader>2";
        file3 = "<leader>3";
        file4 = "<leader>4";
      };
    };

    treesitter.textobjects = {
      enable = true;
      setupOpts = {
        select = {
          enable = true;
          lookahead = true;
          keymaps = {
            af = "@function.outer";
            "if" = "@function.inner";
            ac = "@class.outer";
            ic = "@class.inner";
            aa = "@parameter.outer";
            ia = "@parameter.inner";
          };
        };
      };
    };

    binds.whichKey.enable = true;
    # nvf's orgmode module claims <leader>o for "+Notes"; our devenv task
    # bindings own that prefix, so move the group labels around.
    binds.whichKey.register = {
      "<leader>n" = "+Notes";
      "<leader>o" = "+Tasks/devenv";
    };

    keymaps = [
      {
        key = "<leader>xx";
        mode = "n";
        action = "<cmd>Trouble diagnostics toggle<CR>";
        desc = "Toggle trouble diagnostics";
      }
      {
        key = "<leader>e";
        mode = "n";
        action = "<cmd>Neotree toggle<CR>";
        desc = "Toggle file tree";
      }
      {
        key = "<C-b>";
        mode = "n";
        action = "<cmd>Neotree toggle<CR>";
        desc = "Toggle file tree (Ctrl-b)";
      }
      # NOTE: <leader>ff/fg/fb/fh/ft/fr are provided by the telescope
      # module itself, no manual keymaps needed.
      # NOTE: nvf's lsp module puts these on <leader>l... (e.g. <leader>lgd);
      # these are the classic vim-style aliases.
      {
        key = "gd";
        mode = "n";
        action = "<cmd>Telescope lsp_definitions<CR>";
        desc = "Go to definition";
      }
      {
        key = "gD";
        mode = "n";
        lua = true;
        action = "function() vim.lsp.buf.declaration() end";
        desc = "Go to declaration";
      }
      {
        key = "gi";
        mode = "n";
        action = "<cmd>Telescope lsp_implementations<CR>";
        desc = "Go to implementation";
      }
      {
        key = "gr";
        mode = "n";
        action = "<cmd>Telescope lsp_references<CR>";
        desc = "List references";
      }
      # Harpoon cycling: Alt-j/k moves up/down through pinned marks.
      # Kept off Alt-h/l (compositor uses those for window switching) and
      # off <leader>1-4 (direct slot jumps, still active).
      {
        key = "<M-j>";
        mode = "n";
        lua = true;
        action = "function() require('harpoon'):list():next() end";
        desc = "Harpoon: next mark";
      }
      {
        key = "<M-k>";
        mode = "n";
        lua = true;
        action = "function() require('harpoon'):list():prev() end";
        desc = "Harpoon: previous mark";
      }
      {
        key = "<leader>oo";
        mode = "n";
        action = "<cmd>DevenvTasksRun<CR>";
        desc = "Devenv: run task/script (Telescope)";
      }
      {
        key = "<leader>ot";
        mode = "n";
        action = "<cmd>DevenvTasksToggle<CR>";
        desc = "Devenv: toggle task list";
      }
      {
        key = "<leader>oa";
        mode = "n";
        action = "<cmd>DevenvTasksActions<CR>";
        desc = "Devenv: task actions";
      }
      {
        key = "<leader>oc";
        mode = "n";
        action = "<cmd>DevenvTasksClear<CR>";
        desc = "Devenv: clear finished jobs";
      }
      {
        key = "<leader>ol";
        mode = "n";
        action = "<cmd>DevenvTasksLog<CR>";
        desc = "Devenv: open process log";
      }
      # Notes / org: n-prefix keeps the o-prefix free for devenv tasks.
      {
        key = "<leader>na";
        mode = "n";
        action = "<cmd>OrgGlobalAgenda<CR>";
        desc = "Notes: global agenda";
      }
      {
        key = "<leader>ng";
        mode = "n";
        action = "<cmd>OrgGlobalNote<CR>";
        desc = "Notes: global inbox note";
      }
      {
        key = "<leader>nG";
        mode = "n";
        action = "<cmd>OrgGlobalCalendar<CR>";
        desc = "Notes: global dated note (agenda)";
      }
      {
        key = "<leader>np";
        mode = "n";
        action = "<cmd>OrgProjectNote<CR>";
        desc = "Notes: project note";
      }
      {
        key = "<leader>nP";
        mode = "n";
        action = "<cmd>OrgProjectCalendar<CR>";
        desc = "Notes: project dated note (agenda)";
      }
      {
        key = "<leader>ni";
        mode = "n";
        action = "<cmd>OrgOpenInbox<CR>";
        desc = "Notes: open global inbox";
      }
      {
        key = "<leader>nv";
        mode = "n";
        action = "<cmd>OrgOpenProjectNotes<CR>";
        desc = "Notes: open project notes";
      }
      {
        key = "<leader>q";
        mode = "n";
        action = "<cmd>qa<CR>";
        desc = "Quit all";
      }
      {
        mode = [
          "i"
          "n"
        ];
        key = "<C-s>";
        action = "<cmd>lua require('conform').format({ async = false, lsp_fallback = true })<CR><cmd>w<CR>";
        desc = "Format and save";
      }
      {
        key = "<leader>h";
        mode = "n";
        action = "<cmd>nohlsearch<CR>";
        desc = "Clear search highlights";
      }
      {
        key = "<leader>gt";
        mode = "n";
        action = "<cmd>tabnew<CR>";
        desc = "New tab";
      }
      {
        key = "<C-t>";
        mode = "n";
        action = "<cmd>tabnew<CR>";
        desc = "New tab";
      }
      {
        key = "<leader>li";
        mode = "n";
        action = "<cmd>checkhealth vim.lsp<CR>";
        desc = "LSP health";
      }
      {
        key = "]d";
        mode = "n";
        lua = true;
        action = "function() vim.diagnostic.goto_next() end";
        desc = "Next diagnostic";
      }
      {
        key = "[d";
        mode = "n";
        lua = true;
        action = "function() vim.diagnostic.goto_prev() end";
        desc = "Previous diagnostic";
      }
      {
        key = "<leader>gg";
        mode = "n";
        lua = true;
        action = ''
          function()
            local Terminal = require("toggleterm.terminal")
            local lazygit = Terminal.Terminal:new({
              cmd = "lazygit",
              direction = "float",
              hidden = true,
            })
            lazygit:toggle()
          end
        '';
        desc = "Toggle lazygit";
      }
    ];

    extraPlugins = {
      tiny-inline-diagnostic = {
        package = pkgs.vimPlugins.tiny-inline-diagnostic-nvim;
        setup = ''
          require("tiny-inline-diagnostic").setup({ preset = "modern" })
        '';
      };
      vim-visual-multi = {
        package = pkgs.vimPlugins.vim-visual-multi;
      };
      devenv-tasks = {
        package = devenvTasks;
        setup = ''
          require("devenv-tasks").setup({
            -- devenv.nix is scanned immediately; devenv verification runs in
            -- the background and merges in its built-in tasks/processes.
            -- Set verify_with_devenv = false to skip that entirely.
            timeout = 120000,
            verify_with_devenv = true,
            env = { DEVENV_TUI = "false" },
            auto_open_log = true,
            task_list = {
              width = { 60, 0.25 },
              min_width = 30,
            },
          })
        '';
      };
      org-shortcuts = {
        package = orgShortcuts;
        setup = ''
          require("org-shortcuts").setup({
            global_inbox = "~/Documents/org/inbox.org",
            project_file = "NOTES.org",
          })
        '';
      };
    };

    extraPackages = with pkgs; [
      devenv
      prettierd
      phpPackages.php-cs-fixer
      stylua
      nixfmt
      gofumpt
      rustfmt
      dart
      qt6.qtdeclarative
      cppcheck
      bear
      gdb
      tailwindcss-language-server
      intelephense
    ];

    luaConfigPre = ''
      rawset(vim.lsp.handlers, "textDocument/documentColor", nil)
      pcall(vim.lsp.document_color.enable)

      vim.schedule(function()
        local ok, ui = pcall(require, "flutter-tools.ui")
        if ok then
          local orig = ui.notify
          ui.notify = function(msg, level, opts)
            if type(msg) == "string" and msg:find("lsp.color", 1, true) then return end
            return orig(msg, level, opts)
          end
        end
      end)
    '';

    luaConfigRC = {
      # -------------------------------------------------------------------------
      # PICO-8 project detection
      # -------------------------------------------------------------------------
      # The single source of truth for "which PICO-8 project does this file
      # belong to": the nearest directory, walking up and INCLUDING the file's
      # own directory, that contains a .p8 cart.
      #
      # One project per directory is the layout: ~/Projects/pico-8/shmup/ holds
      # untitled.p8 and shmup.lua, and that directory is the project.
      #
      # It has to be a global, because two different places need it: the
      # filetype detection (is this .lua file PICO-8 code?) and the LSP
      # root_dir (which workspace does the server scan?). When they disagree,
      # the filetype says "PICO-8" but the server looks in the wrong
      # directory and completions come back empty.
      #
      # Note: vim.fs.parents() returns only the ANCESTORS of a directory, it
      # does not include the directory itself. Walking it directly would skip
      # the file's own folder and land one level too high, which put every
      # project in the same workspace.
      pico8-project = entryBefore [ "filetype" ] ''
        function _G.pico8_project_dir(path)
          if not path or path == "" then return nil end
          local dir = vim.fs.dirname(path)
          while dir and dir ~= "" do
            if #vim.fn.glob(dir .. "/*.p8", false, true) > 0 then
              return dir
            end
            local parent = vim.fs.dirname(dir)
            if parent == dir then break end
            dir = parent
          end
          return nil
        end
      '';

      base16-no-telescope = entryBefore [ "theme" ] ''
        -- Opt out of base16-colorscheme's Telescope highlights so Telescope
        -- keeps its stock look. Must run before the theme setup below.
        pcall(function()
          require("base16-colorscheme").with_config({ telescope = false })
        end)
      '';

      clipboard-hybrid = entryAfter [ "basic" ] ''
        -- Hybrid clipboard: auto-detects Linux (Wayland/X11) / WSL / tmux / SSH
        -- Priority: 1) win32yank.exe on WSL, 2) native wl-copy/xclip when available (even inside tmux, not SSH) -> yy global, 3) OSC52 fallback
        pcall(function() vim.opt.clipboard = "unnamedplus" end)

        local function is_wsl()
          if vim.fn.has("wsl") == 1 then return true end
          if os.getenv("WSL_DISTRO_NAME") ~= nil then return true end
          if os.getenv("WSL_INTEROP") ~= nil then return true end
          if vim.fn.filereadable("/proc/sys/fs/binfmt_misc/WSLInterop") == 1 then return true end
          local f = io.open("/proc/version", "r")
          if f then
            local c = f:read("*a"); f:close()
            if c and (c:lower():find("microsoft") or c:lower():find("wsl")) then return true end
          end
          return false
        end

        local in_tmux = os.getenv("TMUX") ~= nil
        local in_ssh = os.getenv("SSH_TTY") ~= nil or os.getenv("SSH_CONNECTION") ~= nil
        local has_win32yank = vim.fn.executable("win32yank.exe") == 1
        local has_wl_copy = vim.fn.executable("wl-copy") == 1
        local has_wl_paste = vim.fn.executable("wl-paste") == 1
        local has_xclip = vim.fn.executable("xclip") == 1
        local has_xsel = vim.fn.executable("xsel") == 1
        local wsl = is_wsl()

        if wsl and has_win32yank then
          vim.g.clipboard = {
            name = "win32yank-wsl",
            copy = {
              ["+"] = "win32yank.exe -i --crlf",
              ["*"] = "win32yank.exe -i --crlf",
            },
            paste = {
              ["+"] = "win32yank.exe -o --lf",
              ["*"] = "win32yank.exe -o --lf",
            },
            cache_enabled = 0,
          }
        elseif (has_wl_copy or has_xclip or has_xsel) and not in_ssh then
          -- Native clipboard available and not over SSH: use it even inside tmux
          -- wl-copy/xclip make yy global across nvim instances (no OSC52 needed)
          pcall(function() vim.opt.clipboard = "unnamedplus" end)
        elseif in_ssh or not (has_wl_copy or has_xclip or has_xsel) then
          -- OSC52 fallback, tmux-aware (writes directly to client_tty when inside tmux)
          local ok, osc52 = pcall(require, "vim.ui.clipboard.osc52")
          if ok and osc52 then
            local function osc52_copy(reg)
              return function(lines, regtype)
                -- Try tmux client_tty passthrough first for reliability inside tmux
                if in_tmux then
                  local ok_tty, tty = pcall(function()
                    return vim.fn.system('tmux display -p "#{client_tty}" 2>/dev/null'):gsub("%s+", "")
                  end)
                  if ok_tty and tty and tty ~= "" then
                    local text = table.concat(lines, "\n")
                    local b64
                    local ok_b64, enc = pcall(vim.base64.encode, text)
                    if ok_b64 then
                      b64 = enc
                    else
                      b64 = vim.fn.system("base64 -w0", text):gsub("%s+", "")
                    end
                    local esc = string.format("\027]52;c;%s\027\\", b64)
                    local f = io.open(tty, "wb")
                    if f then
                      f:write(esc)
                      f:close()
                      return
                    end
                  end
                end
                -- Fallback to built-in OSC52 (writes to stdout, requires tmux allow-passthrough)
                return osc52.copy(reg)(lines, regtype)
              end
            end

            local function make_paste(reg)
              return function()
                if has_win32yank then
                  return { vim.fn.systemlist("win32yank.exe -o --lf 2>/dev/null"), vim.fn.getregtype(reg) }
                elseif has_wl_paste then
                  return { vim.fn.systemlist("wl-paste --no-newline 2>/dev/null", { "" }, 1), vim.fn.getregtype(reg) }
                elseif has_xclip then
                  return { vim.fn.systemlist("xclip -o -selection clipboard 2>/dev/null", { "" }, 1), vim.fn.getregtype(reg) }
                elseif has_xsel then
                  return { vim.fn.systemlist("xsel -o -b 2>/dev/null", { "" }, 1), vim.fn.getregtype(reg) }
                else
                  -- Last resort: avoid OSC52 query (often blocked); use current unnamed register
                  -- User can paste from host via terminal's bracketed paste (Ctrl-Shift-V)
                  -- To enable OSC52 paste query, uncomment: return osc52.paste(reg)()
                  return { vim.fn.split(vim.fn.getreg(""), "\n"), vim.fn.getregtype("") }
                end
              end
            end

            vim.g.clipboard = {
              name = "OSC52-tmux-hybrid",
              copy = { ["+"] = osc52_copy("+"), ["*"] = osc52_copy("*") },
              paste = { ["+"] = make_paste("+"), ["*"] = make_paste("*") },
              cache_enabled = 0,
            }
          else
            -- Fallback string shorthand if lua module not available (older nvim)
            vim.g.clipboard = "osc52"
          end
        else
          -- Fallback: ensure unnamedplus (covers any remaining native case)
          pcall(function() vim.opt.clipboard = "unnamedplus" end)
        end
      '';

      cmp-ctrlp = ''
        vim.keymap.set("i", "<C-p>", function()
          require("cmp").complete()
        end, { desc = "Trigger nvim-cmp completion" })
      '';

      telescope-soften = entryAfter [ "pluginConfigs" ] ''
        -- Tone down Telescope's match highlighting: keep the match color so
        -- you can still see *what* matched, but drop the bold that makes
        -- results look heavy against the paled base16 theme. Re-applied on
        -- ColorScheme so theme reloads don't bring the bold back.
        local function soften_telescope_hl()
          for _, group in ipairs({ "TelescopeMatching", "TelescopeSelectionCaret" }) do
            local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = group, link = false })
            if ok and type(hl) == "table" and next(hl) ~= nil then
              hl.bold = false
              pcall(vim.api.nvim_set_hl, 0, group, hl)
            end
          end
        end
        vim.api.nvim_create_autocmd("ColorScheme", {
          callback = soften_telescope_hl,
          desc = "Keep Telescope match highlight non-bold",
        })
        vim.schedule(soften_telescope_hl)
      '';

      cmp-tmux-fix = entryAfter [ "pluginConfigs" ] ''
        -- Extra cmp mappings that bypass tmux C-h/j/k/l interception
        -- Provides <C-n>/<C-p>/<Tab>/<S-Tab>/<Down>/<Up> as alternatives to <C-j>/<C-k>
        -- and re-asserts <C-j>/<C-k> after is_vim fix; mappings are lazy so they work before cmp loads
        vim.schedule(function()
          local function has_words_before()
            local line, col = unpack(vim.api.nvim_win_get_cursor(0))
            return col ~= 0 and vim.api.nvim_buf_get_lines(0, line - 1, line, true)[1]:sub(col, col):match("%s") == nil
          end

          local function cmp_next(fallback)
            local ok, cmp = pcall(require, "cmp")
            if ok and cmp.visible() then
              return cmp.select_next_item()
            end
            local luasnip_ok, luasnip = pcall(require, "luasnip")
            if luasnip_ok and luasnip.locally_jumpable(1) then
              return luasnip.jump(1)
            end
            if has_words_before() then
              if ok then return cmp.complete() end
            end
            if fallback then return fallback() end
            vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, true, true), "n", true)
          end

          local function cmp_prev(fallback)
            local ok, cmp = pcall(require, "cmp")
            if ok and cmp.visible() then
              return cmp.select_prev_item()
            end
            local luasnip_ok, luasnip = pcall(require, "luasnip")
            if luasnip_ok and luasnip.locally_jumpable(-1) then
              return luasnip.jump(-1)
            end
            if fallback then return fallback() end
            vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<S-Tab>", true, true, true), "n", true)
          end

          -- Re-assert C-j/C-k (ensures they work even if tmux mis-detects)
          vim.keymap.set("i", "<C-j>", cmp_next, { desc = "cmp next (C-j)" })
          vim.keymap.set("i", "<C-k>", cmp_prev, { desc = "cmp prev (C-k)" })
          -- Alternatives that tmux never intercepts
          vim.keymap.set("i", "<C-n>", cmp_next, { desc = "cmp next (C-n alt)" })
          -- C-p: keep original trigger when not navigating
          vim.keymap.set("i", "<C-p>", function(fallback)
            local ok, cmp = pcall(require, "cmp")
            local luasnip_ok, luasnip = pcall(require, "luasnip")
            if (ok and cmp.visible()) or (luasnip_ok and luasnip.locally_jumpable(-1)) then
              return cmp_prev(fallback)
            end
            if ok then return cmp.complete() end
            if fallback then return fallback() end
          end, { desc = "cmp prev / trigger" })
          vim.keymap.set("i", "<Tab>", cmp_next, { desc = "cmp next (Tab)" })
          vim.keymap.set("i", "<S-Tab>", cmp_prev, { desc = "cmp prev (S-Tab)" })
          vim.keymap.set("i", "<Down>", function(fallback)
            local ok, cmp = pcall(require, "cmp")
            if ok and cmp.visible() then return cmp.select_next_item() end
            if fallback then return fallback() end
          end, { desc = "cmp next (Down)" })
          vim.keymap.set("i", "<Up>", function(fallback)
            local ok, cmp = pcall(require, "cmp")
            if ok and cmp.visible() then return cmp.select_prev_item() end
            if fallback then return fallback() end
          end, { desc = "cmp prev (Up)" })
        end)
      '';
    };
  };
}
