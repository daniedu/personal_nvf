-- Discovery of devenv tasks, scripts and processes.
--
-- devenv 2.x exposes these as Nix attrs, but the CLI has shipped several
-- shapes over time:
--   * `devenv eval tasks`       -> { tasks = { <name> = ... } }
--   * `devenv tasks list --json`-> either a map or a list of names/tables
--   * `devenv tasks list`       -> human readable text (old versions)
-- Probe them in order and normalize the result to a sorted list of names.
--
-- Discovery is asynchronous: `devenv eval` can take a long time on a cold
-- cache, and blocking on it would freeze Neovim when opening the task list.

local M = {}

local timeout_ms = 30000

---Set the timeout used for each devenv discovery probe (milliseconds).
function M.set_timeout(ms)
  timeout_ms = ms
end

local function command(dir, args)
  local cmd = { "devenv" }
  for _, arg in ipairs(args) do
    table.insert(cmd, arg)
  end
  return cmd
end

---Launch a devenv command without blocking Neovim.
local function launch_async(dir, args, callback)
  local ok, err = pcall(function()
    return vim.system(command(dir, args), {
      cwd = dir,
      text = true,
      timeout = timeout_ms,
    }, function(res)
      vim.schedule(function()
        callback(res)
      end)
    end)
  end)
  if not ok then
    vim.schedule(function()
      callback({ code = "spawn-failed", stdout = "", stderr = tostring(err) })
    end)
  end
end

local wrapper_keys = { tasks = true, scripts = true }

---Collect names from a decoded JSON value (map, list of strings, or list of
---{ name = ... } tables). `devenv eval <attr>` wraps results in a single key.
local function json_names(stdout)
  local ok, data = pcall(vim.json.decode, stdout or "")
  if not ok or type(data) ~= "table" then
    return {}
  end
  local count = 0
  for _ in pairs(data) do
    count = count + 1
  end
  if count == 1 then
    local key, value = next(data)
    if wrapper_keys[key] and type(value) == "table" then
      data = value
    end
  end
  local names = {}
  for key, value in pairs(data) do
    if type(key) == "string" and key ~= "" then
      table.insert(names, key)
    elseif type(value) == "string" and value ~= "" then
      table.insert(names, value)
    elseif type(value) == "table" and type(value.name) == "string" and value.name ~= "" then
      table.insert(names, value.name)
    end
  end
  table.sort(names)
  return names
end

local skip_lines = {
  available = true,
  tasks = true,
  task = true,
  list = true,
  no = true,
  error = true,
  warning = true,
  failed = true,
}

---Conservative parser for the human readable `devenv tasks list` output.
local function parse_tasks_text(stdout)
  local names = {}
  for line in string.gmatch(stdout or "", "[^\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" then
      local tok = trimmed:match("^([%w_][%w%-%._:]*)")
      local first = tok and tok:lower()
      if tok and not skip_lines[first] and (tok:find(":", 1, true) or trimmed == tok) then
        table.insert(names, tok)
      end
    end
  end
  table.sort(names)
  return names
end

---Fast static discovery: read `devenv.nix` directly instead of waiting for
---`devenv eval`. This catches the common dotted and attrset definitions:
---  tasks."ns:name".exec = ...
---  scripts.hello.exec = ...
---  processes.myproc.exec = ...
---  tasks = { "ns:name" = { exec = ... }; }
---It's deliberately a cheap heuristic; the async devenv probes still run
---afterwards to add built-in tasks and confirm the names.
local function strip_comments(src)
  local lines = {}
  for line in (src .. "\n"):gmatch("([^\n]*)\n") do
    table.insert(lines, (line:gsub("#.*$", "")))
  end
  return table.concat(lines, "\n")
end

local function scan_kind(src, kind)
  local names, seen = {}, {}
  local function add(name)
    if name ~= "" and not seen[name] then
      seen[name] = true
      table.insert(names, name)
    end
  end

  -- Dotted form: kind.foo.exec = ... / kind."foo:bar".exec = ...
  for name in src:gmatch(kind .. "%s*%.%s*\"([^\"]+)\"%s*%.%s*exec%s*=") do
    add(name)
  end
  for name in src:gmatch(kind .. "%s*%.%s*([%w_%-]+)%s*%.%s*exec%s*=") do
    add(name)
  end

  -- Attrset form: kind = { ... }; scan just that body for `name = {` and
  -- `name.exec =` definitions.
  for body in src:gmatch(kind .. "%s*=%s*{(.-)\n%s*};") do
    for name in body:gmatch("\"([^\"]+)\"%s*=%s*{") do
      add(name)
    end
    for name in body:gmatch("([%w_%-]+)%s*=%s*{") do
      add(name)
    end
    for name in body:gmatch("\"([^\"]+)\"%s*%.%s*exec%s*=") do
      add(name)
    end
    for name in body:gmatch("([%w_%-]+)%s*%.%s*exec%s*=") do
      add(name)
    end
  end

  table.sort(names)
  return names
end

---@return string[] tasks, string[] scripts, string[] processes
function M.parse_file(dir)
  dir = dir or vim.fn.getcwd()
  local path = dir .. "/devenv.nix"
  if vim.fn.filereadable(path) ~= 1 then
    return {}, {}, {}
  end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= "table" then
    return {}, {}, {}
  end
  local src = strip_comments(table.concat(lines, "\n")):sub(1, 262144)
  return scan_kind(src, "tasks"), scan_kind(src, "scripts"), scan_kind(src, "processes")
end

local function record(dbg, label, res, parse)
  local entry = { label = label, code = res and res.code or "spawn-failed", names = {} }
  if res and res.code == 0 then
    entry.names = parse(res.stdout or "")
  else
    entry.err = res and (res.stderr or "") or ""
  end
  table.insert(dbg, entry)
  return entry.names
end

---Discover tasks and scripts asynchronously.
---Both `eval` probes run in parallel; the text fallbacks only run if the
---first one returned no names. `callback(tasks, scripts, debug)` is invoked
---on the main loop once every probe has finished.
function M.discover_async(dir, callback)
  dir = dir or vim.fn.getcwd()
  callback = callback or function() end

  local dbg = {}
  local tasks, scripts = {}, {}
  local remaining = 2
  local finished = false

  local function finish()
    if finished or remaining > 0 then
      return
    end
    finished = true
    callback(tasks, scripts, dbg)
  end

  launch_async(dir, { "eval", "tasks" }, function(res)
    tasks = record(dbg, "eval tasks", res, json_names)
    if #tasks == 0 then
      launch_async(dir, { "tasks", "list", "--json" }, function(json_res)
        tasks = record(dbg, "tasks list --json", json_res, json_names)
        if #tasks == 0 then
          launch_async(dir, { "tasks", "list" }, function(text_res)
            tasks = record(dbg, "tasks list", text_res, parse_tasks_text)
            remaining = remaining - 1
            finish()
          end)
        else
          remaining = remaining - 1
          finish()
        end
      end)
    else
      remaining = remaining - 1
      finish()
    end
  end)

  launch_async(dir, { "eval", "scripts" }, function(res)
    scripts = record(dbg, "eval scripts", res, json_names)
    remaining = remaining - 1
    finish()
  end)
end

---Whether `dir` looks like a devenv project.
function M.is_project(dir)
  dir = dir or vim.fn.getcwd()
  return vim.fn.filereadable(dir .. "/devenv.nix") ~= 0
    or vim.fn.filereadable(dir .. "/devenv.yaml") ~= 0
end

function M.format_debug(dir, tasks, scripts, dbg)
  local exe = vim.fn.exepath("devenv")
  local lines = {
    "dir: " .. dir,
    "devenv: " .. (exe ~= "" and exe or "(not on PATH)"),
    "devenv.nix readable: " .. vim.fn.filereadable(dir .. "/devenv.nix"),
    "devenv.yaml readable: " .. vim.fn.filereadable(dir .. "/devenv.yaml"),
    string.format("tasks (%d): %s", #tasks, table.concat(tasks, ", ")),
    string.format("scripts (%d): %s", #scripts, table.concat(scripts, ", ")),
  }
  for _, entry in ipairs(dbg) do
    local err = (entry.err or ""):gsub("\27%[[%d;]*m", ""):gsub("%s+", " "):sub(1, 300)
    table.insert(lines, string.format(
      "[%s] exit=%s names=%d%s",
      entry.label, tostring(entry.code), #entry.names,
      err ~= "" and (" err: " .. err) or ""
    ))
  end
  return lines
end

---Asynchronous version of the debug command.
function M.debug(dir, callback)
  dir = dir or vim.fn.getcwd()
  M.discover_async(dir, function(tasks, scripts, dbg)
    callback(M.format_debug(dir, tasks, scripts, dbg))
  end)
end

return M
