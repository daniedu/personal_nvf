-- Output cleaning and the devenv 2.x process-log tailer.
--
-- devenv 2.x draws a colored status UI even with `--no-tui` when stdout is a
-- pty. We keep the pty (the `up` supervisor needs it) but scrub that chatter
-- before showing output, and tail the real process logs from
-- `.devenv/run/processes/logs/<name>.{stdout,stderr}.log` into a clean tab.

local M = {}
local uv = vim.uv or vim.loop

---Strip ANSI escapes, carriage returns and leading status glyphs.
function M.clean_line(line)
  line = line:gsub("\27%[[%d;?]*[A-Za-z]", "")
  line = line:gsub("\r", "")
  line = line:gsub("^%s*[•●○◌✓✔✗✖]+%s*", "")
  return line
end

-- EDIT THIS LIST if devenv chatter leaks into the output view.
-- Anchored Lua patterns, matched against each cleaned line.
local CHATTER_PATTERNS = {
  "^%s*$",
  "^{%s*$",
  "^}%s*$",
  "^{%s*}%s*$",
  "^%s*✓",
  "^%s*✗",
  "^%s*✖",
  "^%s*%d+ of %d+",
  "^%s*%d+ %a+ed%s*$",
  "^%s*%d+ %a+%s*,%s*%d+ %a+",
  "^%s*No command%s*",
  "^%s*Loading tasks",
  "^%s*Evaluating",
  "^%s*Configuring shell",
  "^%s*Running tasks",
  "^%s*Running processes",
  "^%s*Succeeded",
  "^%s*Failed",
  "^%s*Skipped",
  "^%s*Running%s+%S+%s*$",
  "^%s*%d+%.?%d*%s*m?s%s*$",
  "^%s*%d+%s*m%s*%d+%s*s%s*$",
  "in %d+%.?%d*%s*m?s%s*$",
}

-- Plain substrings matched anywhere in the cleaned line. Deliberately not
-- bare "devenv": lines like "[myproc] built from devenv tasks" must survive.
local CHATTER_SUBSTR = {
  "devenv:", "devenv.",
  "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏",
}

local function is_chatter(raw)
  local line = M.clean_line(raw)
  for _, pattern in ipairs(CHATTER_PATTERNS) do
    if line:match(pattern) then
      return true
    end
  end
  for _, sub in ipairs(CHATTER_SUBSTR) do
    if line:find(sub, 1, true) then
      return true
    end
  end
  return false
end

M.is_chatter = is_chatter

---Follow the tail of a buffer only when one of its windows is already at the
---end, so scrolled-up reading is never yanked away.
local function follow_tail(bufnr, before)
  for _, winid in ipairs(vim.fn.win_findbuf(bufnr)) do
    if vim.api.nvim_win_is_valid(winid) then
      local ok, cursor = pcall(vim.api.nvim_win_get_cursor, winid)
      if ok and cursor[1] >= before then
        local count = vim.api.nvim_buf_line_count(bufnr)
        pcall(vim.api.nvim_win_set_cursor, winid, { count, 0 })
      end
    end
  end
end

M.follow_tail = follow_tail

local function is_live(bufnr)
  return bufnr ~= nil and vim.api.nvim_buf_is_valid(bufnr)
end

local Tailer = {}
Tailer.__index = Tailer

---Create a tailer for one devenv process.
---@param opts table fields: dir, name, tail_ctx, max_lines, trim_to, poll_ms,
---                          auto_open, title
function Tailer:new(opts)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.bo[bufnr].filetype = "DevenvProcessLog"
  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].bufhidden = "hide"
  vim.bo[bufnr].swapfile = false
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    "== process log: " .. (opts.title or opts.name) .. " ==",
    "",
  })

  local base = opts.dir .. "/.devenv/run/processes/logs/" .. opts.name
  local obj = setmetatable({
    bufnr = bufnr,
    dir = opts.dir,
    name = opts.name,
    title = opts.title or opts.name,
    paths = { [base .. ".stdout.log"] = false, [base .. ".stderr.log"] = true },
    offsets = {},
    sizes = {},
    timer = nil,
    opened = false,
    tail_ctx = opts.tail_ctx or 100,
    max_lines = opts.max_lines or 5000,
    trim_to = opts.trim_to or 4000,
    poll_ms = opts.poll_ms or 500,
    auto_open = opts.auto_open ~= false,
  }, self)
  return obj
end

function Tailer:append(lines)
  if #lines == 0 or not is_live(self.bufnr) then
    return
  end
  local before = vim.api.nvim_buf_line_count(self.bufnr)
  vim.api.nvim_buf_set_lines(self.bufnr, -1, -1, false, lines)
  local count = vim.api.nvim_buf_line_count(self.bufnr)
  if count > self.max_lines then
    vim.api.nvim_buf_set_lines(self.bufnr, 0, count - self.trim_to, false, {})
  end
  if self.opened then
    follow_tail(self.bufnr, before)
  end
end

---Focus (or create a tab for) the log buffer.
function Tailer:open()
  if not is_live(self.bufnr) then
    return
  end
  for _, winid in ipairs(vim.fn.win_findbuf(self.bufnr)) do
    if vim.api.nvim_win_is_valid(winid) then
      vim.api.nvim_set_current_win(winid)
      return
    end
  end
  local curwin = vim.api.nvim_get_current_win()
  vim.cmd.tabnew()
  vim.api.nvim_win_set_buf(0, self.bufnr)
  if vim.api.nvim_win_is_valid(curwin) then
    vim.api.nvim_set_current_win(curwin)
  end
  self.opened = true
end

local function maybe_auto_open(self)
  if not self.opened and self.auto_open then
    self.opened = true
    local curwin = vim.api.nvim_get_current_win()
    vim.schedule(function()
      if not is_live(self.bufnr) then
        return
      end
      for _, winid in ipairs(vim.fn.win_findbuf(self.bufnr)) do
        if vim.api.nvim_win_is_valid(winid) then
          return
        end
      end
      vim.cmd.tabnew()
      vim.api.nvim_win_set_buf(0, self.bufnr)
      if vim.api.nvim_win_is_valid(curwin) then
        vim.api.nvim_set_current_win(curwin)
      end
    end)
  end
end

local function poll_one(self, path, is_err)
  if vim.fn.filereadable(path) ~= 1 then
    return
  end
  local size = vim.fn.getfsize(path)
  if size == self.sizes[path] then
    return
  end
  self.sizes[path] = size

  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= "table" then
    return
  end
  local offset = self.offsets[path]
  local fresh
  if offset == nil then
    fresh = {}
    local from = math.max(1, #lines - self.tail_ctx + 1)
    for i = from, #lines do
      table.insert(fresh, lines[i])
    end
  elseif #lines < offset then
    fresh = { "--- log restarted ---" }
    for _, line in ipairs(lines) do
      table.insert(fresh, line)
    end
  else
    fresh = {}
    for i = offset + 1, #lines do
      table.insert(fresh, lines[i])
    end
  end
  self.offsets[path] = #lines
  if is_err then
    for i, line in ipairs(fresh) do
      fresh[i] = "[stderr] " .. line
    end
  end
  self:append(fresh)
  maybe_auto_open(self)
end

function Tailer:start()
  self:stop()
  if uv == nil then
    return
  end
  local ok, timer = pcall(uv.new_timer)
  if not ok or timer == nil then
    return
  end
  self.timer = timer
  timer:start(self.poll_ms, self.poll_ms, vim.schedule_wrap(function()
    if not is_live(self.bufnr) then
      return
    end
    for path, is_err in pairs(self.paths) do
      poll_one(self, path, is_err)
    end
  end))
end

function Tailer:stop()
  if self.timer ~= nil then
    pcall(function()
      self.timer:stop()
    end)
    pcall(function()
      self.timer:close()
    end)
    self.timer = nil
  end
end

function Tailer:reset()
  self:stop()
  self.offsets = {}
  self.sizes = {}
  self.opened = false
  if is_live(self.bufnr) then
    vim.api.nvim_buf_set_lines(self.bufnr, 0, -1, false, {
      "== process log: " .. self.title .. " ==",
      "",
    })
  end
end

function Tailer:destroy()
  self:stop()
  local bufnr = self.bufnr
  self.bufnr = nil
  if is_live(bufnr) then
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end
end

M.Tailer = Tailer
return M
