-- Task-list window and selection UI for devenv-tasks.

local M = {}

local ctx = nil
local win = nil
local buf = nil
local line_map = {}
local ns = vim.api.nvim_create_namespace("devenv-tasks")

local GLYPH = {
  running = "●",
  success = "✓",
  failed = "✗",
  stopped = "■",
}

local HILIGHT = {
  running = "DevenvTasksRunning",
  success = "DevenvTasksSuccess",
  failed = "DevenvTasksFailed",
  stopped = "DevenvTasksStopped",
}

local function setup_highlights()
  vim.api.nvim_set_hl(0, "DevenvTasksTitle", { default = true, link = "Title" })
  vim.api.nvim_set_hl(0, "DevenvTasksSection", { default = true, link = "Statement" })
  vim.api.nvim_set_hl(0, "DevenvTasksItem", { default = true, link = "Normal" })
  vim.api.nvim_set_hl(0, "DevenvTasksHint", { default = true, link = "Comment" })
  vim.api.nvim_set_hl(0, "DevenvTasksRunning", { default = true, link = "DiagnosticInfo" })
  vim.api.nvim_set_hl(0, "DevenvTasksSuccess", { default = true, link = "DiagnosticOk" })
  vim.api.nvim_set_hl(0, "DevenvTasksFailed", { default = true, link = "DiagnosticError" })
  vim.api.nvim_set_hl(0, "DevenvTasksStopped", { default = true, link = "DiagnosticWarn" })
end

function M.init(context)
  ctx = context
  setup_highlights()
end

local function list_width()
  local cfg = ctx.config.task_list or {}
  local max_w = cfg.width or { 60, 0.25 }
  local min_w = cfg.min_width or 30
  local by_columns = math.floor(vim.o.columns * (max_w[2] or 0.25))
  return math.max(min_w, math.min(max_w[1] or 60, by_columns))
end

function M.is_open()
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

local function selected()
  local item = line_map[vim.fn.line(".")]
  if not item then
    return nil
  end
  return item
end

local function set_keymaps()
  vim.keymap.set("n", "q", M.close, { buffer = buf, silent = true, desc = "DevenvTasks: close" })
  vim.keymap.set("n", "r", function()
    ctx.actions.refresh()
  end, { buffer = buf, silent = true, desc = "DevenvTasks: refresh" })
  vim.keymap.set("n", "<CR>", function()
    local item = selected()
    if not item then
      return
    end
    if item.kind == "job" then
      if item.job.status == "running" then
        ctx.actions.open_output(item.job)
      else
        ctx.actions.run({ kind = item.job.kind, name = item.job.name, label = item.job.name })
      end
    else
      ctx.actions.run(item)
    end
  end, { buffer = buf, silent = true, desc = "DevenvTasks: run / open output" })
  vim.keymap.set("n", "o", function()
    local item = selected()
    if item and item.kind == "job" then
      ctx.actions.open_output(item.job)
    end
  end, { buffer = buf, silent = true, desc = "DevenvTasks: open output" })
  vim.keymap.set("n", "l", function()
    local item = selected()
    if item and item.kind == "job" and item.job.kind == "process" then
      ctx.actions.open_log(item.job)
    end
  end, { buffer = buf, silent = true, desc = "DevenvTasks: open process log" })
  vim.keymap.set("n", "s", function()
    local item = selected()
    if item and item.kind == "job" then
      ctx.actions.stop(item.job)
    end
  end, { buffer = buf, silent = true, desc = "DevenvTasks: stop job" })
  vim.keymap.set("n", "c", function()
    ctx.actions.clear()
  end, { buffer = buf, silent = true, desc = "DevenvTasks: clear finished" })
end

function M.open()
  if M.is_open() then
    vim.api.nvim_set_current_win(win)
    return
  end

  vim.cmd("leftabove vsplit")
  win = vim.api.nvim_get_current_win()

  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "devenvtasks"
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    pcall(vim.api.nvim_buf_set_name, buf, "devenv-tasks")
    set_keymaps()
  end

  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_set_width(win, list_width())
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].winfixwidth = true
  M.render()
end

function M.close()
  if M.is_open() then
    vim.api.nvim_win_close(win, true)
  end
  win = nil
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

local function elapsed(job)
  local finish = job.ended or os.time()
  local secs = math.max(0, finish - job.start)
  if secs < 60 then
    return secs .. "s"
  end
  return string.format("%dm %ds", math.floor(secs / 60), secs % 60)
end

function M.render()
  if ctx == nil or buf == nil or not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local lines = {}
  local hl = {}
  line_map = {}

  local function add(line, group, col_start, col_end, item)
    table.insert(lines, line)
    local row = #lines - 1
    if group then
      table.insert(hl, { row = row, group = group, from = col_start or 0, to = col_end or #line })
    end
    if item then
      line_map[#lines] = item
    end
  end

  add(" Devenv Tasks  [" .. ctx.cwd() .. "]", "DevenvTasksTitle", 0, -1)
  add(" " .. string.rep("─", math.max(8, list_width() - 2)), "DevenvTasksHint", 0, -1)

  add(" Jobs:", "DevenvTasksSection", 0, -1)
  local jobs = ctx.get_jobs()
  if #jobs == 0 then
    add("  (none)", "DevenvTasksHint", 0, -1)
  end
  for _, job in ipairs(jobs) do
    local glyph = GLYPH[job.status] or "?"
    local text = string.format("  %s %-38s %-8s %s", glyph, job.name, job.status, elapsed(job))
    add(text, HILIGHT[job.status] or "DevenvTasksItem", 2, 3, { kind = "job", job = job })
  end

  add("", nil)
  add(" Available:", "DevenvTasksSection", 0, -1)
  local items = ctx.get_items()
  if #items == 0 then
    if ctx.is_discovering and ctx.is_discovering() then
      add("  (discovering devenv tasks…)", "DevenvTasksHint", 0, -1)
    else
      add("  (no devenv project here)", "DevenvTasksHint", 0, -1)
    end
  end
  for _, item in ipairs(items) do
    add("  ▸ " .. item.label, "DevenvTasksItem", 0, -1, item)
  end

  add("", nil)
  add(" <CR> run/open  s stop  o output  l log  r refresh  c clear  q close", "DevenvTasksHint", 0, -1)

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, entry in ipairs(hl) do
    vim.api.nvim_buf_add_highlight(buf, ns, entry.group, entry.row, entry.from, entry.to)
  end
end

---Pick one item through vim.ui.select (Telescope when the ui-select
---extension is installed).
function M.pick(items, prompt, callback)
  -- Telescope is lazily loaded in this config; forcing it here guarantees
  -- vim.ui.select renders as a Telescope picker instead of the built-in list.
  pcall(function()
    require("lz.n").trigger_load("telescope")
  end)
  pcall(require("telescope").load_extension, "ui-select")
  vim.ui.select(items, {
    prompt = prompt,
    format_item = function(item)
      return item.label or tostring(item)
    end,
  }, callback)
end

return M
