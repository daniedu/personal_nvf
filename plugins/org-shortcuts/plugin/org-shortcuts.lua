if vim.g.loaded_org_shortcuts then
  return
end
vim.g.loaded_org_shortcuts = true

require("org-shortcuts").setup()
