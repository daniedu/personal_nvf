-- devenv-tasks: a small, self-contained task runner UI for devenv projects.
--
-- Discovers `devenv tasks` / `devenv scripts` and supervises them directly,
-- so no external task-runner plugin is needed. Output is scrubbed of devenv's
-- status UI; process logs are tailed from .devenv/run/processes/logs/.

local discover = require("devenv-tasks.discover")
local logutil = require("devenv-tasks.log")
local ui = require("devenv-tasks.ui")

local M = {}

local defaults = {
  -- Devenv eval can be slow on a cold cache; discovery is async now, so a
  -- generous timeout doesn't freeze Neovim.
  timeout = 120000,
  -- Parse devenv.nix immediately and verify with devenv in the background.
  -- Set to false to use only the static scan (fastest, but devenv's built-in
  -- tasks won't be listed).
  verify_with_devenv = true,
  env = { DEVENV_TUI = "false" },
  auto_open_log = true,
  task_list = {
    width = { 60, 0.25 },
    min_width = 30,
  },
}

local state = {
  opts = vim.deepcopy(defaults),
  jobs = {},
  items = {},
  next_id = 1,
  commands_ready = false,
  discovering = false,
  pending_refresh = {},
}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "devenv-tasks" })
end

local function cwd()
  return vim.fn.getcwd()
end

---Prefix stderr lines and follow the tail when the viewer is already there.
local function append_lines(job, lines)
  if #lines == 0 or not vim.api.nvim_buf_is_valid(job.bufnr) then
    return
  end
  local before = vim.api.nvim_buf_line_count(job.bufnr)
  vim.api.nvim_buf_set_lines(job.bufnr, -1, -1, false, lines)
  local count = vim.api.nvim_buf_line_count(job.bufnr)
  if count > job.max_lines then
    vim.api.nvim_buf_set_lines(job.bufnr, 0, count - job.trim_to, false, {})
  end
  logutil.follow_tail(job.bufnr, before)
end

---Turn jobstart callback chunks into whole, cleaned lines.
local function handle_chunk(job, data, is_err)
  local key = is_err and "err" or "out"
  local parts = {}
  for i, line in ipairs(data) do
    if i == 1 and job.partial[key] ~= "" then
      table.insert(parts, job.partial[key] .. line)
    else
      table.insert(parts, line)
    end
  end
  job.partial[key] = table.remove(parts) or ""

  local keep = {}
  for _, line in ipairs(parts) do
    if line ~= "" then
      -- `up` stdout is only lifecycle chatter on devenv 2.x. For tasks and
      -- scripts the same text may be real output, so filter only processes.
      if job.kind ~= "process" or not logutil.is_chatter(line) then
        local clean = logutil.clean_line(line)
        if is_err then
          clean = "[stderr] " .. clean
        end
        table.insert(keep, clean)
      end
    end
  end
  append_lines(job, keep)
end

local function spec_for(item, dir)
  if item.kind == "process" then
    return {
      cmd = { "devenv", "--no-tui", "up", item.name },
      name = "devenv process " .. item.name,
      tail = item.name,
    }
  elseif item.kind == "task" then
    -- --show-output streams per-task logs so long builds don't look stuck.
    return {
      cmd = { "devenv", "--no-tui", "tasks", "run", "--show-output", item.name },
      name = "devenv task " .. item.name,
    }
  elseif item.kind == "script" then
    return {
      cmd = { "devenv", "--no-tui", "shell", item.name },
      name = "devenv script " .. item.name,
    }
  end
  return nil
end

---jobstart's `env` option expects a dictionary of string values.
local function env_dict(env)
  local dict = {}
  for key, value in pairs(env or {}) do
    dict[key] = tostring(value)
  end
  return dict
end

local function merge_names(a, b)
  local seen, out = {}, {}
  for _, name in ipairs(a) do
    if not seen[name] then
      seen[name] = true
      table.insert(out, name)
    end
  end
  for _, name in ipairs(b) do
    if not seen[name] then
      seen[name] = true
      table.insert(out, name)
    end
  end
  table.sort(out)
  return out
end

local function items_from(tasks, scripts, processes)
  local items, seen = {}, {}
  local function add(kind, name, label)
    local key = kind .. ":" .. name
    if not seen[key] then
      seen[key] = true
      table.insert(items, { kind = kind, name = name, label = label })
    end
  end
  for _, task in ipairs(tasks or {}) do
    local proc = task:match("^devenv:processes:(.+)$")
    if proc then
      add("process", proc, "devenv process: " .. proc)
    else
      add("task", task, "devenv task: " .. task)
    end
  end
  for _, script in ipairs(scripts or {}) do
    add("script", script, "devenv script: " .. script)
  end
  for _, proc in ipairs(processes or {}) do
    add("process", proc, "devenv process: " .. proc)
  end
  table.sort(items, function(a, b)
    return a.label < b.label
  end)
  return items
end

local function warn_if_empty(dir)
  if #state.items == 0 then
    notify(
      "No devenv tasks or scripts found in " .. dir .. " (try :DevenvTasksDebug)",
      vim.log.levels.WARN
    )
  end
end

---Discover tasks/scripts. The fast path reads devenv.nix directly (no
---subprocess), so the picker/list opens immediately; devenv verification
---runs in the background and merges in built-in tasks and processes.
function M.refresh(callback)
  if state.discovering then
    if callback then
      table.insert(state.pending_refresh, callback)
    end
    return
  end

  local dir = cwd()
  if not discover.is_project(dir) then
    state.items = {}
    ui.render()
    if callback then
      callback(state.items)
    end
    return
  end

  -- Fast, synchronous pass over devenv.nix.
  local file_tasks, file_scripts, file_processes = discover.parse_file(dir)
  state.items = items_from(file_tasks, file_scripts, file_processes)
  ui.render()

  if not state.opts.verify_with_devenv then
    warn_if_empty(dir)
    if callback then
      callback(state.items)
    end
    return
  end

  state.discovering = true
  ui.render()
  notify("Found " .. #state.items .. " in devenv.nix; verifying with devenv…")

  discover.discover_async(dir, function(tasks, scripts)
    state.discovering = false
    state.items = items_from(
      merge_names(tasks, file_tasks),
      merge_names(scripts, file_scripts),
      file_processes
    )
    ui.render()
    warn_if_empty(dir)
    if callback then
      callback(state.items)
    end
    local pending = state.pending_refresh
    state.pending_refresh = {}
    for _, fn in ipairs(pending) do
      fn(state.items)
    end
  end)
end

---Start a devenv task/script/process in the background.
function M.run(item)
  if item == nil or item.kind == nil or item.name == nil then
    return
  end
  local dir = cwd()
  local spec = spec_for(item, dir)
  if spec == nil then
    return
  end

  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.bo[bufnr].filetype = "DevenvOutput"
  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].bufhidden = "hide"
  vim.bo[bufnr].swapfile = false
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    "== " .. spec.name .. " ==",
    "",
  })

  local job = {
    id = state.next_id,
    kind = item.kind,
    name = item.name,
    cmd = spec.cmd,
    cwd = dir,
    status = "running",
    start = os.time(),
    ended = nil,
    bufnr = bufnr,
    jobid = nil,
    tailer = nil,
    partial = { out = "", err = "" },
    max_lines = 5000,
    trim_to = 4000,
  }
  state.next_id = state.next_id + 1
  table.insert(state.jobs, job)

  local jobid = vim.fn.jobstart(spec.cmd, {
    cwd = dir,
    env = env_dict(state.opts.env),
    pty = true,
    on_stdout = function(_, data)
      handle_chunk(job, data, false)
    end,
    on_stderr = function(_, data)
      handle_chunk(job, data, true)
    end,
    on_exit = function(_, code)
      job.ended = os.time()
      if job.status ~= "stopped" then
        job.status = code == 0 and "success" or "failed"
      end
      if job.tailer then
        -- Leave the final log lines visible; stop polling after completion.
        vim.schedule(function()
          if job.tailer then
            job.tailer:stop()
          end
        end)
      end
      append_lines(job, { "", "[exited " .. tostring(code) .. "]" })
      ui.render()
    end,
  })

  if jobid <= 0 then
    job.status = "failed"
    append_lines(job, { "[failed to start job]" })
    ui.render()
    notify("Failed to start " .. spec.name, vim.log.levels.ERROR)
    return
  end
  job.jobid = jobid

  if spec.tail then
    job.tailer = logutil.Tailer:new({
      dir = dir,
      name = spec.tail,
      title = spec.name,
      auto_open = state.opts.auto_open_log,
    })
    job.tailer:start()
  end

  notify("Started " .. spec.name)
  ui.render()
end

---Stop a running job.
function M.stop(job)
  if job == nil or job.status ~= "running" or job.jobid == nil then
    return
  end
  vim.fn.jobstop(job.jobid)
  job.status = "stopped"
  job.ended = os.time()
  if job.tailer then
    job.tailer:stop()
  end
  ui.render()
end

local function open_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  for _, winid in ipairs(vim.fn.win_findbuf(bufnr)) do
    if vim.api.nvim_win_is_valid(winid) then
      vim.api.nvim_set_current_win(winid)
      return
    end
  end
  local curwin = vim.api.nvim_get_current_win()
  vim.cmd.tabnew()
  vim.api.nvim_win_set_buf(0, bufnr)
  if vim.api.nvim_win_is_valid(curwin) then
    vim.api.nvim_set_current_win(curwin)
  end
end

function M.open_output(job)
  if job then
    open_buffer(job.bufnr)
  end
end

function M.open_log(job)
  if job and job.tailer then
    job.tailer:open()
  else
    notify("No process log for " .. ((job and job.name) or "this job"), vim.log.levels.WARN)
  end
end

---Dispose of finished jobs; running jobs are left alone.
function M.clear()
  local keep = {}
  for _, job in ipairs(state.jobs) do
    if job.status == "running" then
      table.insert(keep, job)
    else
      if job.tailer then
        job.tailer:destroy()
      end
      if vim.api.nvim_buf_is_valid(job.bufnr) then
        vim.api.nvim_buf_delete(job.bufnr, { force = true })
      end
    end
  end
  state.jobs = keep
  ui.render()
end

function M.open()
  -- Open immediately; discovery fills the list in when it finishes.
  ui.open()
  M.refresh()
end

function M.toggle()
  if ui.is_open() then
    ui.close()
  else
    M.open()
  end
end

---Quick picker: choose a task/script/process to run.
function M.run_picker()
  -- Never block on `devenv eval`: show the picker as soon as discovery ends.
  M.refresh(function(items)
    if #items == 0 then
      return
    end
    ui.pick(items, "Devenv tasks/scripts> ", function(item)
      if item then
        M.run(item)
      end
    end)
  end)
end

---Picker of actions on running jobs, plus a few global actions.
function M.actions_picker()
  local choices = {}
  for _, job in ipairs(state.jobs) do
    if job.status == "running" then
      table.insert(choices, {
        label = "Stop: " .. job.name,
        action = function()
          M.stop(job)
        end,
      })
    end
    table.insert(choices, {
      label = "Output: " .. job.name,
      action = function()
        M.open_output(job)
      end,
    })
    if job.tailer then
      table.insert(choices, {
        label = "Log: " .. job.name,
        action = function()
          M.open_log(job)
        end,
      })
    end
  end
  table.insert(choices, { label = "Refresh tasks", action = M.refresh })
  table.insert(choices, { label = "Clear finished jobs", action = M.clear })
  table.insert(choices, { label = "Run a task/script...", action = M.run_picker })
  ui.pick(choices, "Devenv action> ", function(choice)
    if choice then
      choice.action()
    end
  end)
end

function M.log()
  -- Prefer the most recent running process job, then any process job.
  local candidate
  for _, job in ipairs(state.jobs) do
    if job.tailer and job.status == "running" then
      candidate = job
    end
  end
  if not candidate then
    for i = #state.jobs, 1, -1 do
      if state.jobs[i].tailer then
        candidate = state.jobs[i]
      end
    end
  end
  if candidate then
    M.open_log(candidate)
  else
    notify("No devenv process log open", vim.log.levels.WARN)
  end
end

function M.debug()
  notify("Probing devenv in " .. cwd() .. "…")
  discover.debug(cwd(), function(lines)
    notify(table.concat(lines, "\n"), vim.log.levels.INFO)
  end)
end

local function define_commands()
  if state.commands_ready then
    return
  end
  state.commands_ready = true
  vim.api.nvim_create_user_command("DevenvTasks", function()
    M.open()
  end, { desc = "Open the devenv task list" })
  vim.api.nvim_create_user_command("DevenvTasksToggle", function()
    M.toggle()
  end, { desc = "Toggle the devenv task list" })
  vim.api.nvim_create_user_command("DevenvTasksRun", function()
    M.run_picker()
  end, { desc = "Pick and run a devenv task/script/process" })
  vim.api.nvim_create_user_command("DevenvTasksActions", function()
    M.actions_picker()
  end, { desc = "Pick an action on a devenv job" })
  vim.api.nvim_create_user_command("DevenvTasksClear", function()
    M.clear()
  end, { desc = "Clear finished devenv jobs" })
  vim.api.nvim_create_user_command("DevenvTasksLog", function()
    M.log()
  end, { desc = "Open the latest devenv process log" })
  vim.api.nvim_create_user_command("DevenvTasksRefresh", function()
    M.refresh(function()
      notify("Refreshed devenv tasks in " .. cwd())
    end)
  end, { desc = "Refresh devenv task/script discovery" })
  vim.api.nvim_create_user_command("DevenvTasksDebug", function()
    M.debug()
  end, { desc = "Debug devenv task/script discovery" })
end

---Configure the plugin. Safe to call more than once.
function M.setup(opts)
  state.opts = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
  discover.set_timeout(state.opts.timeout)
  ui.init({
    config = state.opts,
    cwd = cwd,
    get_jobs = function()
      return state.jobs
    end,
    get_items = function()
      return state.items
    end,
    is_discovering = function()
      return state.discovering
    end,
    actions = {
      run = M.run,
      refresh = M.refresh,
      stop = M.stop,
      open_output = M.open_output,
      open_log = M.open_log,
      clear = M.clear,
    },
  })
  define_commands()
  return M
end

return M
