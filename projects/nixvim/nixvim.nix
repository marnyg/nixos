{ pkgs, lib, config, ... }: {
  options = { };

  imports = [ ./langs ./lsp.nix ./treesitter.nix ./cmp.nix ];

  config = {
    opts = {
      relativenumber = true; # Show relative line numbers
      timeoutlen = 500;
      foldlevel = 20;
      foldmethod = "expr";
      conceallevel = 2;
      expandtab = true;
      shiftwidth = 2;
      tabstop = 2;
    };
    autoCmd = [
      {
        event = [ "FileType" ];
        desc = "Set up vim-dadbod-completion for SQL files";
        pattern = [ "sql" "mysql" "plsql" ];
        callback = {
          __raw = ''
            function()
              require('cmp').setup.buffer({ sources = {{ name = 'vim-dadbod-completion' }} })
            end
          '';
        };
      }
      {
        event = [ "BufEnter" "BufWinEnter" ];
        desc = "Enable spell checking and set textwidth to 101 when entering a neorg file";
        pattern = [ "*.norg" ];
        command = ''
          set spell
          set tw=100
        '';
      }
      {
        event = [ "BufLeave" "BufWinLeave" ];
        desc = "Disable spell checking and set textwidth to 0 when leaving a neorg file";
        pattern = [ "*.norg" ];
        command = ''
          set nospell
          set tw=0
        '';
      }
      {
        event = [ "BufReadPost" ];
        pattern = [ "*" ];
        desc = "Set the cursor to previous position when opening a file";
        callback = {
          __raw = ''
            function()
              local last_pos = vim.fn.line("'\"")
              if last_pos > 0 and last_pos <= vim.fn.line("$") then
                vim.api.nvim_win_set_cursor(0, {last_pos, 0})
              end
            end
          '';
        };
      }
    ];

    globals = { };
    colorschemes.catppuccin = { enable = true; };
    diagnostic.settings.virtual_text = true;

    extraConfigLua = /*lua*/''
      -- Pre-warm ImageMagick: on Darwin, Defender scans the binary + dylibs on
      -- first exec (~16s cold), blowing image.nvim's hard-coded 10s resize
      -- timeout. Running it once in the background at startup pays that cost
      -- before any diagram/image render needs it.
      if vim.fn.has('mac') == 1 and vim.fn.executable('magick') == 1 then
        vim.system({ 'magick', '-version' }, { timeout = 60000 }, function() end)
      end

      local map = vim.keymap.set

      -- Rex pane navigation: ctrl+h/j/k/l move between Neovim windows and
      -- on into the neighbouring Rex pane. Rex's half is in
      -- nix/modules/home/programs/rex/init.lua: it passes these keys through
      -- when Neovim (or neorex) is the pane's program. Inside tmux,
      -- vim-tmux-navigator keeps its own mappings.
      if vim.env.REX_SESSION and not vim.env.TMUX then
        vim.g.tmux_navigator_no_mappings = 1
        -- the Rex app on macOS doesn't put rex on PATH
        local rex = vim.fn.exepath('rex')
        if rex == "" and vim.env.REX_BIN_DIR then rex = vim.env.REX_BIN_DIR .. '/rex' end
        local function rex_focus(direction)
          if rex == "" then return end
          vim.system({
            rex, 'api', 'call', 'session.focus_direction',
            vim.json.encode({ session_id = vim.env.REX_SESSION, direction = direction, wrap = false }),
          }, { text = true }, function() end)
        end
        for key, direction in pairs({ h = 'left', j = 'down', k = 'up', l = 'right' }) do
          map('n', '<C-' .. key .. '>', function()
            -- under neorex every window is a Rex pane, and Rex knows where they are
            if vim.g.neorex then return rex_focus(direction) end
            local before = vim.api.nvim_get_current_win()
            vim.cmd.wincmd(key)
            if vim.api.nvim_get_current_win() == before then rex_focus(direction) end
          end, { silent = true, desc = 'Focus the window or Rex pane to the ' .. direction })
        end
      end

      -- better indenting
      map("v", ">", ">gv", { noremap = true, silent = true })
      map("v", "<", "<gv", { noremap = true, silent = true })

      -- Move selected line / block of text in visual mode
      map("x", "K", ":move '<-2<CR>gv-gv", { noremap = true, silent = true })
      map("x", "J", ":move '>+1<CR>gv-gv", { noremap = true, silent = true })

      map('n', '[d', vim.diagnostic.goto_prev, { desc = 'Go to previous [D]iagnostic message' })
      map('n', ']d', vim.diagnostic.goto_next, { desc = 'Go to next [D]iagnostic message' })
      map('n', '<leader>e', vim.diagnostic.open_float, { desc = 'Show diagnostic [E]rror messages' })
      map('n', '<leader>q', vim.diagnostic.setloclist, { desc = 'Open diagnostic [Q]uickfix list' })
      map('n', '<leader>.', ":e %:p:h<CR>", { desc = 'Open folder of current file' })
      map('t', '<Esc><Esc>', '<C-\\><C-n>', { desc = 'Exit terminal mode' })

      map("n", "<leader>x", "<cmd>.lua<CR>", { desc = "Execute the current line" })
      map("v", "<leader>x", ":'<,'>lua<CR>", { desc = "Execute selected Lua code" })
      map("n", "<leader><leader>x", "<cmd>source %<CR>", { desc = "Execute the current file" })

      -- Make library path available to LuaJIT FFI
      local nats_lib_path = "${import ./nats-c.nix { inherit pkgs; }}/lib"
      -- Detect platform for library extension
      local lib_ext = vim.fn.has("mac") == 1 and "dylib" or "so"
      package.cpath = package.cpath .. ";" .. nats_lib_path .. "/?." .. lib_ext
      -- Also set a global for direct library loading
      vim.g.nats_library_path = nats_lib_path .. "/libnats." .. lib_ext

    '';

    extraLuaPackages = luapkgs: [
      (luapkgs.callPackage ./natsLua.nix { })
    ];

    extraPackages = with pkgs; [
      fd
      gcc
      nixpkgs-fmt
      ripgrep
      fzf
      shellcheck
      websocat
      #ollama
      imagemagick
      # mermaid-cli # `mmdc` binary used by diagram.nvim to render mermaid blocks
      ty
    ] ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
      pngpaste
    ];

    langs.ocaml.enable = true;
    langs.elixir.enable = true;
    langs.python.enable = true;
    langs.golang.enable = true;
    langs.rust.enable = true;
    langs.terraform.enable = true;
    langs.gleam.enable = true;
    langs.lean.enable = true;
    langs.quint.enable = true;
    langs.nickel.enable = true;

    lsp.servers.ty = {
      enable = true;
      config = {
        cmd = [
          "ty"
          "server"
        ];
        filetypes = [
          "python"
        ];
        root_dir = {
          __raw = ''
            require('lspconfig.util').root_pattern('pyproject.toml', 'uv.lock', '.git')
          '';
        };
      };
    };

    plugins = {
      lsp.enable = true;
      lsp.servers.jsonls.enable = true;
      lsp.servers.html.enable = true;
      lsp.servers.postgres_lsp.enable = true;
      #lsp.servers.leanls.enable = true;

      #lsp.inlayHints.enable = true;

      # copilot-cmp = {
      #   enable = true;
      # };
      # copilot-lua = {
      #   enable = true;
      #   suggestion.enabled = false;
      #   panel.enabled = false;
      #   filetypes = {
      #     markdown = true;
      #     cvs = false;
      #     gitcommit = true;
      #     gitrebase = true;
      #     help = false;
      #     hgcommit = true;
      #     svn = false;
      #     yaml = true;
      #   };
      # };
      friendly-snippets.enable = true;

      # Render mermaid/plantuml/d2 diagrams in markdown buffers (backend: image.nvim)
      diagram = {
        enable = false;
        settings = {
          integrations = [
            { __raw = "require('diagram.integrations.markdown')"; }
          ];
          renderer_options = {
            mermaid = {
              theme = "forest";
            } // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
              # nixpkgs can't ship chromium on darwin, so mmdc/puppeteer has no
              # browser. Point it at the system Chrome via a puppeteer config.
              cli_args = [
                "-p"
                (toString (pkgs.writeText "puppeteer-config.json" (builtins.toJSON {
                  executablePath = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
                })))
              ];
            };
          };
        };
      };

      image.enable = true;
      # neorex runs Neovim headless, with no terminal on stdout. Every
      # image.nvim backend throws at setup then, which aborted the rest of
      # init.lua. Nothing could show an image there anyway, so skip it.
      image.callSetup = false;
      image.luaConfig.post = ''
        if not vim.g.neorex then
          require("image").setup(${lib.nixvim.toLuaObject config.plugins.image.settings})
        end
      '';
      image.settings = {
        max_height_window_percentage = 50;
        max_width_window_percentage = 50;
        tmux_show_only_in_active_window = true;
        editor_only_render_when_focused = true;
        integrations = {
          markdown = {
            editor_only_render_when_focused = true;
            only_render_image_at_cursor = false;
            only_render_image_at_cursor_mode = "popup";
          };
        };
      };

      minuet = {
        enable = true;
        settings = {
          provider = "openai_compatible";
          # provider = "openai_fim_compatible";
          # The chat model only ever returns one candidate anyway.
          n_completions = 1;
          # Measured 0.8-2.7s per request; a timeout fails silently.
          request_timeout = 4;
          # Throttle drops requests instead of deferring them, so stopping
          # inside the window leaves the final text without a request.
          # Debounce (default 400ms) is enough on its own.
          throttle = 0;
          # throttle = 1500; # -- Increase to reduce costs and avoid rate limits
          # debounce = 600; #-- Increase to reduce costs and avoid rate limits
          provider_options = {
            # openai_fim_compatible = {
            #   # -- this will start ollamma in the background
            #   api_key = "TERM";
            #   name = "Ollama";
            #   end_point = "http://nixos:11434/v1/completions";
            #   # model = "qwen2.5-coder:7b";
            #   model = "magistral";
            #   optional = {
            #     max_tokens = 56;
            #     top_p = 0.9;
            #   };
            #   template = {
            #     prompt__raw = ''function(context_before_cursor, context_after_cursor, _)
            #             return '<|fim_prefix|>'
            #                 .. context_before_cursor
            #                 .. '<|fim_suffix|>'
            #                 .. context_after_cursor
            #                 .. '<|fim_middle|>'
            #         end
            #         '';
            #     suffix = false;
            #   };
            # };
            openai_compatible = {
              api_key = "OPENROUTER_API_KEY";
              end_point = "https://openrouter.ai/api/v1/chat/completions";
              #kodel = "xiaomi/mimo-v2-flash:free";
              model = "google/gemma-4-31b-it";

              name = "Openrouter";
              optional = {
                max_tokens = 200;
                max_output_tokens = 200;
                #top_p = 0.9;
                # provider = {
                #   #-- Prioritize throughput for faster completion
                #   sort = "latency";
                # };
                stream = true;
              };
            };
          };
          context_window = 12000;

          virtualtext = {
            # Otherwise ghost text is skipped whenever the cmp menu is open,
            # which is most of the time while typing a word.
            show_on_completion_menu = true;
            auto_trigger_ft = [ ];
            keymap = {
              #TODO: change to not use alt

              # accept whole completion
              accept = "<Tab>";
              # accept one line
              #accept_line = "<S-Tab>";
              # accept n lines (prompts for number)
              # e.g. "A-z 2 CR" will accept 2 lines
              #accept_n_lines = "<A-z>";
              # Cycle to prev completion item; or manually invoke completion
              #prev = "<A-N>";
              # Cycle to next completion item; or manually invoke completion
              next = "<S-Tab>";
              #dismiss = "<A-e>";
            };
          };
        };
      };


      gitsigns.enable = true;

      indent-blankline = {
        enable = true;
        settings.scope = {
          enabled = true;
          show_start = true;
        };
      };

      telescope = {
        enable = true;
        extensions.fzf-native.enable = true;
        extensions.ui-select.enable = true;

        extensions.frecency.enable = true;
        extensions.media-files.enable = true;
        extensions.undo.enable = true;
        keymaps = {
          #"<C-p>" = { action = "git_files"; desc = "Telescope Git Files"; };
          "<leader>sh" = { action = "help_tags"; options.desc = "[S]earch [H]elp"; };
          "<leader>sk" = { action = "keymaps"; options.desc = "[S]earch [K]eymaps"; };
          "<leader>sf" = { action = "find_files"; options.desc = "[S]earch [F]iles"; };
          "<leader>ff" = { action = "frecency"; options.desc = "[F]recuant [F]iles"; };
          "<leader>su" = { action = "undo"; options.desc = "[S]earch [U]ndo"; };
          "<leader>ss" = { action = "builtin"; options.desc = "[S]earch [S]elect Telescope"; };
          "<leader>sw" = { action = "grep_string"; options.desc = "[S]earch current [W]ord"; };
          "<leader>sg" = { action = "live_grep"; options.desc = "[S]earch by [G]rep"; };
          "<leader>sd" = { action = "diagnostics"; options.desc = "[S]earch [D]iagnostics"; };
          "<leader>sr" = { action = "resume"; options.desc = "[S]earch [R]esume"; };
          "<leader>s," = { action = "oldfiles"; options.desc = "[S]earch Recent Files (\",\" for repeat)"; };
          "<leader><leader>" = { action = "buffers"; options.desc = "[ ] Find existing buffers"; };
          "<leader>j" = { action = "jsonfly"; options.desc = "[J]sonFly"; };
        };
        luaConfig.post = ''
          vim.keymap.set("n", "<leader>fs", function() require("telescope.builtin").spell_suggest(require("telescope.themes").get_dropdown{}) end, { desc = 'Open [F]ixes for [S]pelling' })
          require("telescope").load_extension("jsonfly")

        '';
      };

      fidget.enable = true;

      harpoon = {
        enable = true;
        enableTelescope = true;
        luaConfig.post = ''
          vim.keymap.set('n', '<leader>a', '<cmd>lua require"harpoon":list():add()<cr>')
          vim.keymap.set('n', '<leader>h', '<cmd>lua require"harpoon".ui:toggle_quick_menu(require"harpoon":list())<cr>')
          vim.keymap.set('n', '<leader>j', '<cmd>lua require"harpoon":list():select(1)<cr>')
          vim.keymap.set('n', '<leader>k', '<cmd>lua require"harpoon":list():select(2)<cr>')
          vim.keymap.set('n', '<leader>l', '<cmd>lua require"harpoon":list():select(3)<cr>')
          vim.keymap.set('n', '<leader>;', '<cmd>lua require"harpoon":list():select(4)<cr>')
        '';
      };
      oil = {
        enable = true;
        settings.keymaps = {
          "<C-l>" = false;
          "<C-h>" = false;
          "<C-s>" = false;
          "<C-r>" = "actions.refresh";
          "y." = "actions.copy_entry_path";
        };
      };
      todo-comments.enable = true;
      tmux-navigator.enable = true;
      web-devicons.enable = true;
      mini = {
        enable = true;
        modules = {
          ai = { n_lines = 500; };
          surround = { };
          trailspace = { };
          notify = { };
          comment = { };
          statusline = { };
          basics = {
            options.extra_ui = true;
            mappings.windows = true;
          };
          # indentscope={ };
        };
        luaConfig.post = /*lua*/''
          vim.notify = require('mini.notify').make_notify()

          -- Toggle minuet on/off
          vim.keymap.set('n', '<leader>cm', function()
            require('minuet.virtualtext').action.toggle_auto_trigger()
            vim.cmd('redrawstatus')
          end, { desc = 'Toggle [C]ode [M]inuet' })

          -- Minuet status for mini.statusline
          local minuet_status = { state = "idle", name = "", n_requests = 0, n_finished = 0, frame = 1 }
          local spinner = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
          local spinner_timer = vim.uv.new_timer()
          local done_timer = vim.uv.new_timer()

          vim.api.nvim_create_autocmd('User', {
            pattern = 'MinuetRequestStartedPre',
            callback = function(ev)
              done_timer:stop()
              minuet_status.name = ev.data.name or ""
              minuet_status.n_requests = ev.data.n_requests or 1
              minuet_status.n_finished = 0
              minuet_status.frame = 1
              minuet_status.state = "pending"
            end,
          })
          vim.api.nvim_create_autocmd('User', {
            pattern = 'MinuetRequestStarted',
            callback = function()
              minuet_status.state = "running"
              spinner_timer:start(0, 100, vim.schedule_wrap(function()
                minuet_status.frame = minuet_status.frame % #spinner + 1
                vim.cmd('redrawstatus')
              end))
            end,
          })
          vim.api.nvim_create_autocmd('User', {
            pattern = 'MinuetRequestFinished',
            callback = function()
              minuet_status.n_finished = minuet_status.n_finished + 1
              if minuet_status.n_finished >= minuet_status.n_requests then
                spinner_timer:stop()
                minuet_status.state = "done"
                vim.cmd('redrawstatus')
                done_timer:start(3000, 0, vim.schedule_wrap(function()
                  minuet_status.state = "idle"
                  vim.cmd('redrawstatus')
                end))
              end
            end,
          })

          local orig_section_filename = MiniStatusline.section_filename
          MiniStatusline.section_filename = function(args)
            local base = orig_section_filename(args)
            if not vim.b.minuet_virtual_text_auto_trigger then
              return base .. ' 󱙺 off'
            end
            local st = minuet_status
            if st.state == "running" then
              local s = spinner[st.frame] .. ' ' .. st.name
              if st.n_requests > 1 then
                s = s .. ' (' .. st.n_finished .. '/' .. st.n_requests .. ')'
              end
              return base .. ' ' .. s
            elseif st.state == "done" then
              return base .. ' ✓ ' .. st.name
            end
            return base .. ' 󱙺'
          end
        '';
      };
      none-ls = {
        enable = true;
        enableLspFormat = true;

        sources = {
          hover.dictionary.enable = true;
          hover.dictionary.settings = ''{filetypes = { "org", "text", "markdown", "norg"}}'';

          code_actions.proselint.enable = true;
          code_actions.proselint.settings = ''{filetypes = { "org", "text", "markdown", "norg"}}'';
          code_actions.gitsigns.enable = true;

          formatting.treefmt.enable = true;
          formatting.treefmt.package = null;
          formatting.treefmt.settings = {
            filetypes = { }; # All filetypes
            formatStdin = true; # Read from formated file from stdin
            condition.__raw = "function() return true end";
          };
        };
      };

      neorg = {
        enable = true;
        telescopeIntegration.enable = true;
        settings.load = {
          "core.defaults" = { __empty = null; };
          "core.ui".__empty = null;
          # these need nvim v10
          "core.tempus".__empty = null;
          "core.ui.calendar".__empty = null;
          # these need nvim v10
          "core.summary" = { __empty = null; };
          "core.concealer".config.icon_preset = "diamond";
          # "core.concealer".config.icon_preset = "varied";
          "core.dirman".config.workspaces.notes = "~/git/notes";
          #"core.dirman".config.workspaces.default = "~/git/notes";
          "core.keybinds".config.default_keybinds = true;
          "core.completion".config = { engine = "nvim-cmp"; };
          "core.integrations.telescope" = { __empty = null; };
          "core.integrations.treesitter" = { __empty = null; };
        };
        luaConfig.post = /*lua*/''

          -- local neorg_callbacks = require("neorg.core.callbacks")
          -- neorg_callbacks.on_event("core.keybinds.events.enable_keybinds", function(_, keybinds)
          --     -- Map all the below keybinds only when the "norg" mode is active
          --     keybinds.map_event_to_mode("norg", {
          --         n = { -- Bind keys in normal mode
          --             { "<leader>nf", "core.integrations.telescope.find_linkable" },
          --             { "<leader>ni", "core.integrations.telescope.insert_link" },
          --         },
          --
          --         i = { -- Bind in insert mode
          --             { "<M-i>", "core.integrations.telescope.insert_link" },
          --         },
          --     }, {
          --         silent = true,
          --         noremap = true,
          --     })
          -- end)



          -- local ui= require('neorg').modules.get_module("core.ui")
          -- vim.print(ui.createDisplay())
          -- local calendar= require('neorg').modules.get_module("core.ui.calendar")
          -- calendar.select_date({callback = function(date) print(date) end})
          -- calendar.open({})
          -- vim.print(calendar.open)


          do
              local _, neorg = pcall(require, "neorg.core")
              local dirman = neorg.modules.get_module("core.dirman")
              local function get_todos(dir, states)
                  local current_workspace = dirman.get_current_workspace()
                  local dir = current_workspace[2]:tostring()
                  require('telescope.builtin').live_grep{ cwd = dir }
                  vim.fn.feedkeys('^ *([*]+|[-]+) +[(]' .. states .. '[)]')
              end
              -- This can be bound to a key
              vim.keymap.set('n', '<leader>nt', function() get_todos('~/git/notes', '[^x_]') end)

              local function new_note(note_name)
                local dirman = require('neorg').modules.get_module("core.dirman")
                local ISO8601_timestamp =os.date("!%Y-%m-%dT%H%M%SZ")
                local file_path = "/zk/" .. ISO8601_timestamp .. ".norg"
                local workspace = "notes"
                local link_string = ":$".. workspace .. file_path .. ":"



                -- insert link to new note
                vim.api.nvim_put({"- " .. "{" .. link_string .. "}" .. "[".. note_name .."]"},"l", false, true)

                dirman.create_file(file_path, workspace, {
                    no_open  = false,  -- open file after creation?
                    force    = false,  -- overwrite file if exists
                    --metadata = { timestamp = ISO8601_timestamp }
                dcd
                })
              end
              local function new_zk_note()
                local note_name
                vim.ui.input({ prompt = "Note name: " }, new_note)
              end

              vim.keymap.set('n', '<leader>nn', function() new_zk_note() end)
          end
          vim.keymap.set('n', '<leader>nj', '<cmd>Neorg journal today<cr>')
          vim.keymap.set('n', '<leader>nr', '<cmd>Neorg return<cr>')

        -- #   require("neorg").setup({
        -- #     load = {
        -- #       ["external.query"] = {
        -- #         index_on_launch = true,
        -- #         update_on_change = true,
        -- #       }
        -- #     }
        -- #   })

          -- set up autocommands
          -- TODO: move neorg to module which also sets up autocommands
          -- vim.api.nvim_create_autocmd({ "BufEnter" }, {
          --   pattern = "*.norg",
          --   callback = function()
          --       vim.opt.spell = true
          --       vim.opt.textwidth = 100
          --   end,
          -- })
        '';
      };

      luasnip = {
        enable = true;
        settings.enable_autosnippets = true;
      };

      octo.enable = false;
      iron = {
        enable = true;
        # lazyLoad.settings.colorscheme = "catppuccin-mocha";
        settings = {
          scratch_repl = true;

          repl_definition = {
            # elixir = {
            #   command = [ "elixir" ];
            # };
            sh = {
              command = [ "zsh" ];
            };
            python = {
              command = [ "uv run python" ];
              format = {
                __raw = ''
                  require("iron.fts.common").bracketed_paste_python
                '';
              };
            };
            nix = {
              command = [ "nix" "repl" "--expr" "import <nixpkgs>{}" ];
            };
            ocaml = {
              command = [ "utop" ];
              format = {
                __raw = ''
                  function(lines)
                    table.insert(lines, ";;\13")
                    return lines
                  end
                '';
              };
            };
          };
          repl_open_cmd = "vertical botright 80 split";

          keymaps = {
            send_motion = "<space>rc";
            visual_send = "<space>rc";
            send_file = "<space>rf";
            send_line = "<space>rl";
            send_paragraph = "<space>rp";
            send_until_cursor = "<space>ru";
            send_mark = "<space>rm";
            mark_motion = "<space>rc";
            mark_visual = "<space>rc";
            remove_mark = "<space>rd";
            cr = "<space>r<cr>";
            interrupt = "<space>r<space>";
            exit = "<space>rq";
            clear = "<space>rl";
          };

          highlight = {
            italic = true;
          };
          ignore_blank_lines = true;
        };
        luaConfig.post = ''
          vim.keymap.set('n', '<space>rs', '<cmd>IronRepl<cr>')
          vim.keymap.set('n', '<space>rr', '<cmd>IronRestart<cr>')
          vim.keymap.set('n', '<space>rh', '<cmd>IronHide<cr>')
          vim.keymap.set('n', '<space>rf', '<cmd>IronFocus<cr>')
        '';
      };

      vim-dadbod = {
        enable = true;
      };
      vim-dadbod-completion = {
        enable = true;
      };
      vim-dadbod-ui = {
        enable = true;
        ##luaConfig.post = ''
        #    vim.keymap.set('n', '<leader>db', '<cmd>DBUIToggle<cr>')
        #  '';
      };
      clipboard-image = {
        enable = true;
      };
      lazygit = {
        #lazygit-nvim # TODO: add keybindings for opening lazygit
        enable = true;
      };
      avante = {
        enable = false;

        luaConfig.post = /*lua*/''
          require("avante").setup({
            model = "agentic",
            provider = "openai",
            providers = {
              openai = {
                hide_in_model_selector = true,
                endpoint = "https://openrouter.ai/api/v1",
              },
              claude_opus = {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              claude_hiku= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              aihubmix= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              ["aihubmix-claude"]= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              openai_gpt_4o= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              ["openai-gpt-4o-mini"] = {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              openai_4o= {
                hide_in_model_selector = true,
                __inherited_from = "openai",
              },
              bedrock = {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              bedrock_claude_3 = {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              vertex_claude = {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              vertex= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              cohere= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              copilot= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              claude= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              ["claude-haiku"]= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              ["claude-opus"]= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              gemini= {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              ["bedrock-claude-3.7-sonnet"] = {
                __inherited_from = "openai",
                hide_in_model_selector = true,
              },
              openrouter_gemini= {
                __inherited_from = "openai",
                hide_in_model_selector = false,
                model = "google/gemini-2.5-pro-preview",
              },
              openrouter_claude_opus = {
                __inherited_from = "openai",
                model = "anthropic/claude-opus-4",
                hide_in_model_selector = false,
              },
              -- does not have tool use
              -- openrouter_deepseek= {
              --   __inherited_from = "openai",
              --
              --   model = "deepseek/deepseek-r1-0528",
              -- },
            },

            -- system_prompt as function ensures LLM always has latest MCP server state
            -- This is evaluated for every message, even in existing chats
            system_prompt = function()
              local hub = require("mcphub").get_hub_instance()
              return hub and hub:get_active_servers_prompt() or ""
            end,
            -- Using function prevents requiring mcphub before it's loaded
            custom_tools = function()
              return {
                require("mcphub.extensions.avante").mcp_tool(),
              }
            end,

          })
          vim.keymap.set('n', '<leader>an', '<cmd>AvanteChatNew<cr>')
          vim.keymap.set('n', '<leader>ah', '<cmd>AvanteHistory<cr>')
          vim.keymap.set('n', '<leader>am', '<cmd>AvanteModels<cr>')

        '';

      };
      marks.enable = true;

    };
    extraPlugins = with pkgs.vimPlugins; [
      img-clip-nvim

      # {
      #   enable = false;
      #   plugin = pkgs.mcphub-nvim; # Added via overlay
      #   config = /*lua*/''
      #     lua <<EOF
      #       require("mcphub").setup({
      #         cmd = "${pkgs.mcphub}/bin/mcp-hub",
      #         extensions = {
      #           avante = {
      #               make_slash_commands = true, -- make /slash commands from MCP server prompts
      #           }
      #         }
      #       })
      #     EOF
      #   '';
      # }
      (
        pkgs.vimUtils.buildVimPlugin {
          pname = "carp-vim";
          version = "unstable";
          src = pkgs.fetchFromGitHub {
            owner = "hellerve";
            repo = "carp-vim";
            rev = "d595753eacb167fbe42939f0cbee37d74e8a53e8";
            hash = "sha256-1QW9HpB7ERz+6trsSKyA6+dZqeHOW1eHOpgcpVX7PO4=";
          };
        }
      )
      # {
      #   plugin =
      #     (pkgs.vimUtils.buildVimPlugin {
      #       name = "neorg-query";
      #       src = pkgs.fetchFromGitHub {
      #         owner = "benlubas";
      #         repo = "neorg-query";
      #         rev = "main";
      #         hash = "sha256-AWB2p9dizeVq5ieLJHU1eL0TjoNIEUwKazVNnFNwO9s=";
      #       };
      #       doCheck = false;
      #     });
      # }
      {
        plugin =

          (pkgs.vimUtils.buildVimPlugin {
            pname = "jsonfly";
            version = "unstable";
            src = pkgs.fetchFromGitHub {
              owner = "Myzel394";
              repo = "jsonfly.nvim";
              rev = "main";
              hash = "sha256-PmYm+vZ0XONoHUo08haBozbXRpN+/LAlr6Fyg7anTNw=";
            };
          });
      }


      # TODO: add https://github.com/chrisgrieser/nvim-various-textobjs
      {
        plugin = boole-nvim;
        config = /*lua*/''
            lua <<EOF
            require('boole').setup({
                mappings = {
                increment = '<C-a>',
                decrement = '<C-x>'
                },
                -- User defined loops
                additions = { },
                allow_caps_additions = { }
                })

          EOF
        '';
      }
    ];
  };
}
