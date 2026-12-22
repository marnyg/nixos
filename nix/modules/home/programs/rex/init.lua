-- Rex configuration. Managed by home-manager (modules.my.rex): edit it in the
-- nixos repo at nix/modules/home/programs/rex/init.lua, not in ~/.config/rex.
-- Originally migrated from tmux, Herdr and Ghostty by Rex itself.

-- cmd+k clears the terminal; the session picker moves to shift+cmd+k.
rex.bind("cmd+k", "com.superlogical.terminal.clear")
rex.bind("shift+cmd+k", "session.switch")

-- Prefix: ctrl+b. Press it twice to send ctrl+b to the program in the pane.
rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })

-- Pane navigation: ctrl+h/j/k/l, shared with Neovim the way vim-tmux-navigator
-- shares them with tmux.
--
-- Rex sees the key first. In a pane whose foreground program is an editor (or
-- fzf, which uses ctrl+j/k itself) the key is passed on untouched, so insert
-- mode, completion and pickers keep it. Neovim's normal-mode mapping (nixvim:
-- projects/nixvim/nixvim.nix, "Rex pane navigation") then moves between its
-- own windows and asks Rex to move on from the last one. Under neorex every
-- Neovim window is a Rex pane, so that mapping asks Rex straight away.
--
-- In any other pane Rex moves focus itself.
local terminal = "com.superlogical.terminal"

local function keeps_navigation_keys(name)
  if not name then return false end
  name = name:lower()
  return name:find("vim", 1, true) ~= nil
    or name:find("neorex", 1, true) ~= nil
    or name == "fzf"
end

-- On macOS a pane that was started with a command of its own, as every neorex
-- pane after the first is, runs it under login(1) and in login's process
-- group. Rex then reports login as the foreground program, so look at the
-- other members of the group.
local function group_keeps_navigation_keys(pid)
  local result = rex.exec({ "pgrep", "-g", tostring(pid), "-l" }, { timeout = 1, stderr = false })
  if not result or not result.ok then return false end
  for line in result.stdout:gmatch("[^\n]+") do
    if keeps_navigation_keys(line:match("^%d+%s+(.+)$")) then return true end
  end
  return false
end

local function program_keeps_navigation_keys(block_id)
  -- fails for a block that isn't a terminal: Rex moves focus then
  local ok, process = pcall(rex.block.call, terminal, "process", { block_id = block_id })
  local foreground = ok and process and process.foreground
  if not foreground then return false end
  if keeps_navigation_keys(foreground.name) or keeps_navigation_keys(foreground.argv0) then return true end
  if foreground.name == "login" and foreground.pid then
    local found, keeps = pcall(group_keeps_navigation_keys, foreground.pid)
    return found and keeps
  end
  return false
end

local function navigate(direction)
  return function(ctx)
    if ctx.block_id and program_keeps_navigation_keys(ctx.block_id) then
      return false -- not handled: Rex sends the key to the program
    end
    rex.session.focus_direction({ direction = direction, wrap = false })
    return true
  end
end

rex.bind("ctrl+h", navigate("left"))
rex.bind("ctrl+j", navigate("down"))
rex.bind("ctrl+k", navigate("up"))
rex.bind("ctrl+l", navigate("right"))

-- The same moves behind the prefix (Herdr's defaults). These never go to the
-- program, so they also work from Neovim's insert mode.
rex.bind("ctrl+b>h", "pane.focus.left")
rex.bind("ctrl+b>j", "pane.focus.down")
rex.bind("ctrl+b>k", "pane.focus.up")
rex.bind("ctrl+b>l", "pane.focus.right")

-- tmux (~/.config/tmux/tmux.conf)
rex.bind("ctrl+b>ctrl+h", "client.tab.previous")
rex.bind("ctrl+b>ctrl+l", "client.tab.next")
rex.bind("ctrl+b>ctrl+j", "session.previous")
rex.bind("ctrl+b>ctrl+k", "session.next")
rex.bind("ctrl+b>ctrl+left", "pane.resize", { amount = 10, direction = "left" })
rex.bind("ctrl+b>ctrl+right", "pane.resize", { amount = 10, direction = "right" })
rex.bind("ctrl+b>ctrl+up", "pane.resize", { amount = 10, direction = "up" })
rex.bind("ctrl+b>ctrl+down", "pane.resize", { amount = 10, direction = "down" })
rex.bind("ctrl+b>r", "client.config.reload")
rex.bind("ctrl+b>shift+'", "pane.split", { direction = "down" })
rex.bind("ctrl+b>shift+5", "pane.split", { direction = "right" })

-- tmux `bind -r`: ctrl+b then ctrl+r enters repeat mode; enter or escape leaves it.
rex.mode("repeat", { exclusive = true })
rex.bind("ctrl+b>ctrl+r", "client.mode.enter", { name = "repeat" })
rex.bind("repeat/enter", "client.mode.exit")
rex.bind("repeat/escape", "client.mode.exit")
rex.bind("repeat/ctrl+h", "client.tab.previous")
rex.bind("repeat/ctrl+l", "client.tab.next")
rex.bind("repeat/ctrl+j", "session.previous")
rex.bind("repeat/ctrl+k", "session.next")
rex.bind("repeat/ctrl+left", "pane.resize", { amount = 10, direction = "left" })
rex.bind("repeat/ctrl+right", "pane.resize", { amount = 10, direction = "right" })
rex.bind("repeat/ctrl+up", "pane.resize", { amount = 10, direction = "up" })
rex.bind("repeat/ctrl+down", "pane.resize", { amount = 10, direction = "down" })

-- Sessionizer: ctrl+b f picks a project and goes to its session, creating it
-- (one shell in the project directory) when there is none. The same projects
-- as tmux-sessionizer (tmux.nix): directories under the roots below, at most
-- four levels down, that hold a .git or an .envrc. A session belongs to a
-- project when its label is the directory's name.
--
-- ~/disks/[!n]* skips the nas1-transfer automount (and any other disk named
-- n*), as tmux.nix does: expanding a glob through it triggers a mount attempt
-- that blocks for seconds when nas1 is unreachable, longer than a client
-- waits for a key's binding to answer.
local shell = "com.superlogical.terminal.shell"
local home = os.getenv("HOME")

local find_projects = [[find "$HOME"/git "$HOME"/disks/[!n]*/git* "$HOME"/disks/[!n]*/archive "$HOME"/disks/[!n]*/etc/nixos -mindepth 1 -maxdepth 4 \( -name .git -prune -o -type f -name .envrc \) -print 2>/dev/null]]

local function project_directories()
  -- find exits non-zero when a root doesn't exist on this machine; what it
  -- printed is still good
  local result, err = rex.exec({ "sh", "-c", find_projects }, { timeout = 20, stderr = false })
  if result == nil then error("sessionizer: " .. tostring(err), 0) end
  local seen, directories = {}, {}
  for line in result.stdout:gmatch("[^\n]+") do
    local directory = line:match("^(.*)/[^/]+$")
    if directory and not seen[directory] then
      seen[directory] = true
      directories[#directories + 1] = directory
    end
  end
  table.sort(directories)
  return directories
end

local function abbreviate_home(path)
  if home and path:sub(1, #home + 1) == home .. "/" then return "~" .. path:sub(#home + 1) end
  return path
end

rex.action({
  name = "sessionizer",
  title = "Open Project Session…",
  description = "Pick a project directory and go to its session, creating it if needed.",
  keywords = "sessionizer project repository switch",
  run = function()
    local list, err = rex.call("session.list")
    if list == nil then error("sessionizer: " .. tostring(err), 0) end
    local session_ids = {}
    for _, session in ipairs(list.sessions or {}) do
      if session.label and not session_ids[session.label] then session_ids[session.label] = session.session_id end
    end

    -- projects with a session first, as tmux-sessionizer lists them
    local items, without_session = {}, {}
    for _, directory in ipairs(project_directories()) do
      local name = directory:match("([^/]+)$")
      local item = { id = directory, title = name, subtitle = abbreviate_home(directory), icon = "folder" }
      if session_ids[name] then
        item.detail = "open"
        items[#items + 1] = item
      else
        without_session[#without_session + 1] = item
      end
    end
    for _, item in ipairs(without_session) do items[#items + 1] = item end

    local directory, why, detail = rex.ui.pick({
      title = "Open project session",
      placeholder = "Filter projects",
      items = items,
    })
    if directory == nil then
      if why == "cancelled" then return end
      error("sessionizer: " .. tostring(why) .. (detail and (": " .. detail) or ""), 0)
    end

    local name = directory:match("([^/]+)$")
    local session_id = session_ids[name]
    if not session_id then
      local created, create_err = rex.call("session.create", {
        label = name,
        initial_windows = { { layout = rex.layout.block({ flavor = shell, options = { cwd = directory } }) } },
      })
      if created == nil then error("sessionizer: " .. tostring(create_err), 0) end
      session_id = created.session_id
    end
    rex.client.queue("session.select", { session_id = session_id })
  end,
})

rex.bind("ctrl+b>f", "sessionizer")

-- Floating programs (tmux display-popup, Herdr's popups): a floating pane over
-- 90% of the tab that runs one program and closes when it exits.

-- The directory a terminal last reported, or its foreground program's.
local function terminal_directory(block_id)
  local ok, reported = pcall(rex.block.call, terminal, "pwd", { block_id = block_id })
  local url = ok and reported and reported.pwd
  if type(url) == "string" then
    local path = url:match("^file://[^/]*(/.*)$")
    if path then
      return (path:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
    end
  end
  local found, process = pcall(rex.block.call, terminal, "process", { block_id = block_id })
  return found and process and process.foreground and process.foreground.cwd or nil
end

local function layout_blocks(node, into)
  if type(node) ~= "table" then return into end
  if node.block_id then into[#into + 1] = node.block_id end
  if node.split then
    layout_blocks(node.split.before, into)
    layout_blocks(node.split.after, into)
  end
  return into
end

-- The focused pane's directory. A pane that doesn't know its own, as every
-- neorex pane after the first doesn't, takes the first one a pane in the same
-- tab knows: in a neorex tab that is Neovim's working directory.
local function working_directory(ctx)
  local directory = ctx.block_id and terminal_directory(ctx.block_id)
  if directory then return directory end
  local view = rex.session.view({})
  for _, window in ipairs(view and view.windows or {}) do
    if window.window_id == view.active_window_id then
      for _, layer in ipairs(window.layers or {}) do
        for _, block_id in ipairs(layout_blocks(layer.layout, {})) do
          directory = terminal_directory(block_id)
          if directory then return directory end
        end
      end
    end
  end
  return nil
end

local function open_floating(ctx, label, command)
  local _, err = rex.session.new_layer({
    bounds = { 0.05, 0.05, 0.9, 0.9 },
    focus = true,
    layout = rex.layout.block({
      flavor = shell,
      label = label,
      options = { command = command, cwd = working_directory(ctx) },
    }),
  })
  if err ~= nil then error(label .. ": " .. tostring(err), 0) end
end

rex.action({
  name = "lazygit",
  title = "Lazygit",
  description = "Open lazygit in a floating pane, in the focused pane's directory.",
  keywords = "git floating popup",
  run = function(ctx) open_floating(ctx, "lazygit", { "lazygit" }) end,
})

rex.bind("ctrl+b>g", "lazygit")

-- rexboard: the agent panes on every host, grouped by what they need. --once
-- is its popup mode: it exits, closing the pane, once a jump lands or on q.
rex.action({
  name = "rexboard",
  title = "Rexboard",
  description = "Open the rexboard agent board in a floating pane.",
  keywords = "agents attention board floating popup",
  run = function(ctx) open_floating(ctx, "rexboard", { "rexboard", "board", "--once" }) end,
})

rex.bind("ctrl+b>b", "rexboard")

-- Herdr (~/.config/herdr/config.toml)
rex.bind("ctrl+b>shift+x", "pane.close")
rex.bind("ctrl+b>shift+7", "client.tab.close")
rex.bind("ctrl+b>x", "session.close")
rex.bind("ctrl+b>shift+g", "session.switch")
rex.bind("ctrl+b>,", "client.tab.rename")
rex.bind("ctrl+b>shift+4", "session.rename")

-- Herdr's resize mode: ctrl+b then shift+r enters it; enter or escape leaves it.
rex.mode("resize", { exclusive = true })
rex.bind("resize/enter", "client.mode.exit")
rex.bind("resize/escape", "client.mode.exit")
rex.bind("ctrl+b>shift+r", "client.mode.enter", { name = "resize" })
rex.bind("resize/left", "pane.resize", { direction = "left" })
rex.bind("resize/down", "pane.resize", { direction = "down" })
rex.bind("resize/up", "pane.resize", { direction = "up" })
rex.bind("resize/right", "pane.resize", { direction = "right" })

-- Ghostty (~/.config/ghostty/config)
rex.bind("shift+cmd+c", "pane.copy")
rex.bind("shift+cmd+v", "pane.paste")
rex.bind("ctrl+shift+c", "pane.copy")
rex.bind("ctrl+shift+v", "pane.paste")
rex.bind("ctrl+shift+a", "pane.select_all")
rex.bind("ctrl+shift+,", "client.config.reload")
rex.bind("ctrl+shift+=", "client.font.increase")
rex.bind("ctrl+=", "client.font.increase")
rex.bind("ctrl+-", "client.font.decrease")

-- neorex: its prompt action, so Neovim can use Rex's pickers and inputs.
-- neorex rewrites this file each time it starts; before its first run the
-- file doesn't exist, and pcall makes that harmless.
pcall(dofile, os.getenv("HOME") .. "/.local/state/neorex/rex.lua")

-- Plugins. They are flake inputs, loaded from the nix store: nix.lua, written
-- by home-manager (rex.nix), says where they and their programs are. Last in
-- the file, so a plugin that fails to load costs none of the bindings above.
local nix = dofile(home .. "/.config/rex/nix.lua")

-- rex-fzf-url: ctrl+b u (tmux-fzf-url's key) lists the URLs in the focused
-- pane's scrollback in a floating fzf. Enter opens one, ctrl+y copies it.
dofile(nix.rex_fzf_url .. "/init.lua").setup({ key = "ctrl+b>u", fzf_path = nix.fzf })

-- tkmp: ctrl+b m previews the markdown file nearest the cursor in a split
-- beside the pane. Pressing it again replaces that split; q closes it.
dofile(nix.tkmp_lua).setup({ key = "ctrl+b>m", bin = nix.tkmp })
