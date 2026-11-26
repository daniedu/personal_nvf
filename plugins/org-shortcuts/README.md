# org-shortcuts.nvim

Small shorthands around `nvim-orgmode` for global and project-local notes.
The capture templates are defined in the parent flake's `config.nix`; this
plugin provides the dynamic project target and user commands.

## Commands

| Command | Purpose |
| --- | --- |
| `:OrgGlobalAgenda` | Open the global agenda |
| `:OrgGlobalNote` | Capture into `~/Documents/org/inbox.org` |
| `:OrgGlobalCalendar` | Capture with a date prompt into the global inbox |
| `:OrgProjectNote` | Capture into `<project>/NOTES.org` |
| `:OrgProjectCalendar` | Capture with a date prompt into `<project>/NOTES.org` |
| `:OrgOpenInbox` | Open the global inbox |
| `:OrgOpenProjectNotes` | Open the current project's notes |

The project root is the nearest directory containing `.git`, `devenv.nix`
or `devenv.yaml`, falling back to the current directory.

## Setup

```lua
require("org-shortcuts").setup({
  global_inbox = "~/Documents/org/inbox.org",
  project_file = "NOTES.org",
  project_markers = { ".git", "devenv.nix", "devenv.yaml" },
})
```

The parent flake calls this from `config.nix` under `extraPlugins`.
