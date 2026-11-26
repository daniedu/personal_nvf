-- Small shorthands around nvim-orgmode: global inbox/agenda and per-project
-- notes. The capture templates themselves are configured in config.nix;
-- this module supplies the dynamic project target and the user commands.

local M = {}

local defaults = {
  global_inbox = "~/Documents/org/inbox.org",
  project_file = "NOTES.org",
  project_markers = { ".git", "devenv.nix", "devenv.yaml" },
}

local state = {
  opts = vim.deepcopy(defaults),
  commands_ready = false,
}

---Nearest project root (git or devenv marker), falling back to cwd.
function M.project_root()
  return vim.fs.root(0, state.opts.project_markers) or vim.fn.getcwd()
end

---Absolute path of the current project's org file.
function M.project_file()
  return M.project_root() .. "/" .. state.opts.project_file
end

function M.global_file()
  return vim.fn.expand(state.opts.global_inbox)
end

local function edit(path)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
end

---Open a capture template by its shortcut (g/G global, p/P project).
local function capture(shortcut)
  require("orgmode").action("capture.open_template_by_shortcut", shortcut)
end

local function define_commands()
  if state.commands_ready then
    return
  end
  state.commands_ready = true

  vim.api.nvim_create_user_command("OrgGlobalAgenda", function()
    require("orgmode").action("agenda.prompt")
  end, { desc = "Open the global org agenda" })

  vim.api.nvim_create_user_command("OrgGlobalNote", function()
    capture("g")
  end, { desc = "Capture a note in the global inbox" })

  vim.api.nvim_create_user_command("OrgGlobalCalendar", function()
    capture("G")
  end, { desc = "Capture a dated note in the global inbox" })

  vim.api.nvim_create_user_command("OrgProjectNote", function()
    capture("p")
  end, { desc = "Capture a note in this project's NOTES.org" })

  vim.api.nvim_create_user_command("OrgProjectCalendar", function()
    capture("P")
  end, { desc = "Capture a dated note in this project's NOTES.org" })

  vim.api.nvim_create_user_command("OrgOpenInbox", function()
    edit(M.global_file())
  end, { desc = "Open the global org inbox" })

  vim.api.nvim_create_user_command("OrgOpenProjectNotes", function()
    edit(M.project_file())
  end, { desc = "Open this project's org notes" })
end

function M.setup(opts)
  state.opts = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
  define_commands()
  return M
end

return M
