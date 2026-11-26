# devenv-tasks.nvim

A small, self-contained Neovim plugin for discovering and running
`devenv` tasks, scripts and processes. It replaces the old inline
Overseer compatibility layer in `config.nix` — no external task runner
is required.

## Commands

| Command | What it does |
| --- | --- |
| `:DevenvTasks` | Open the task list (discovers tasks/scripts first) |
| `:DevenvTasksToggle` | Toggle the task list |
| `:DevenvTasksRun` | Quick picker (Telescope via `vim.ui.select`) to run one |
| `:DevenvTasksActions` | Picker of actions on running jobs |
| `:DevenvTasksLog` | Open the latest devenv process log |
| `:DevenvTasksClear` | Clear finished jobs |
| `:DevenvTasksRefresh` | Re-run discovery in the current directory |
| `:DevenvTasksDebug` | Print discovery diagnostics (useful when nothing shows up) |

## Task-list keymaps

| Key | Action |
| --- | --- |
| `<CR>` | Run the selected item / open a running job's output |
| `s` | Stop the selected running job |
| `o` | Open the selected job's output |
| `l` | Open the selected process's log tab |
| `r` | Refresh discovery |
| `c` | Clear finished jobs |
| `q` | Close the list |

## Setup

The plugin installs defaults on load; call `setup` to override them:

```lua
require("devenv-tasks").setup({
  timeout = 120000, -- per-probe timeout for `devenv eval` (milliseconds)
  verify_with_devenv = true, -- background devenv check; false = file scan only
  env = { DEVENV_TUI = "false" },
  auto_open_log = true,
  task_list = {
    width = { 60, 0.25 }, -- absolute cap, fraction of columns
    min_width = 30,
  },
})
```

In this flake the call lives in `config.nix` under `extraPlugins`.

## Devenv quirks handled

- Everything runs with `--no-tui` and `DEVENV_TUI=false`: under Overseer's
  pty devenv otherwise enables its interactive tree/spinner UI, leaving
  blank gaps in scrollback and stealing arrow keys.
- `tasks run` uses `--show-output` so long builds stream logs.
- `--nix-option log-format raw` is deliberately *not* passed — devenv 2.x
  rejects it.
- Processes (`devenv:processes:<name>`) are routed through `devenv up <name>`
  instead of `tasks run`, which tears them down immediately; their real
  output is tailed from
  `.devenv/run/processes/logs/<name>.{stdout,stderr}.log` into a clean tab,
  with the `up` status chatter filtered out.
- Jobs keep a pty (`jobstart({ pty = true, ... })`) because the `up`
  supervisor needs a tty, but output is fed through callbacks into normal
  buffers — so no terminal-mode key handling is needed.
- Discovery is only active in directories containing `devenv.nix` or
  `devenv.yaml`. It first scans `devenv.nix` directly for `tasks.*.exec`,
  `scripts.*.exec` and `processes.*.exec` definitions, so the picker opens
  instantly with no subprocess. A background `devenv eval` (with fallback to
  `tasks list`) then merges in devenv's built-in tasks and confirms names.
  Set `verify_with_devenv = false` to skip the background check entirely.
