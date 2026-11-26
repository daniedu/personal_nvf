if vim.g.loaded_devenv_tasks then
  return
end
vim.g.loaded_devenv_tasks = true

-- Defaults are installed at load time; user configuration (e.g. nvf's
-- extraPlugins setup) can call require("devenv-tasks").setup(opts) again.
require("devenv-tasks").setup()
