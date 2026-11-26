-- Discovery of devenv tasks, scripts and processes.
--
-- devenv 2.x exposes these as Nix attrs, but the CLI has shipped several
-- shapes over time:
--   * `devenv eval tasks`       -> { tasks = { <name> = ... } }
--   * `devenv tasks list --json`-> either a map or a list of names/tables
--   * `devenv tasks list`       -> human readable text (old versions)
-- Probe them in order and normalize the result to a sorted list of names.

local M = {}

local timeout_ms = 30000

---Set the timeout used for each devenv discovery probe (milliseconds).
function M.set_timeout(ms)
  timeout_ms = ms
end

---Launch a devenv command without waiting for it to finish.
local function launch(dir, args)
  local cmd = { "devenv" }
  for _, arg in ipairs(args) do
    table.insert(cmd, arg)
  end
  local ok, handle = pcall(function()
    return vim.system(cmd, { cwd = dir, text = true, timeout = timeout_ms })
  end)
  if not ok then
    return nil
  end
  return handle
end

local function wait(handle)
  if handle == nil then
    return nil
  end
  local ok, res = pcall(function()
    return handle:wait()
  end)
  if not ok then
    return nil
  end
  return res
end

---Run a devenv command synchronously and return the vim.system result.
---@param dir string
---@param args string[]
---@return table? result
local function run(dir, args)
  return wait(launch(dir, args))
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

---Discover available tasks and scripts in `dir`.
---@param dir string
---@return string[] tasks, string[] scripts, table[] debug
function M.discover(dir)
  dir = dir or vim.fn.getcwd()
  local dbg = {}

  local function record(label, res, parse)
    local entry = { label = label, code = res and res.code or "spawn-failed", names = {} }
    if res and res.code == 0 then
      entry.names = parse(res.stdout or "")
    else
      entry.err = res and (res.stderr or "") or ""
    end
    table.insert(dbg, entry)
    return entry.names
  end

  local function probe(label, args, parse)
    return record(label, run(dir, args), parse)
  end

  -- Both probes evaluate the devenv config; start them together so a cold
  -- evaluation isn't paid twice in sequence.
  local tasks_handle = launch(dir, { "eval", "tasks" })
  local scripts_handle = launch(dir, { "eval", "scripts" })

  local tasks = record("eval tasks", wait(tasks_handle), json_names)
  if #tasks == 0 then
    tasks = probe("tasks list --json", { "tasks", "list", "--json" }, json_names)
  end
  if #tasks == 0 then
    tasks = probe("tasks list", { "tasks", "list" }, parse_tasks_text)
  end
  local scripts = record("eval scripts", wait(scripts_handle), json_names)
  return tasks, scripts, dbg
end

---Whether `dir` looks like a devenv project.
function M.is_project(dir)
  dir = dir or vim.fn.getcwd()
  return vim.fn.filereadable(dir .. "/devenv.nix") ~= 0
    or vim.fn.filereadable(dir .. "/devenv.yaml") ~= 0
end

---Human readable diagnostics for `:DevenvTasksDebug`.
function M.debug(dir)
  dir = dir or vim.fn.getcwd()
  local tasks, scripts, dbg = M.discover(dir)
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

M.run = run
return M
