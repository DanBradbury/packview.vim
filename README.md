# Packview

A plugin manager for mainline Vim, written in Vim9 script. Declare plugins in JSON, commit their exact Git revisions in a lockfile, and use `:Packview` to inspect what actually loaded in this Vim process. The interface takes inspiration from [vim-plug](https://github.com/junegunn/vim-plug) and [lazy.nvim](https://github.com/folke/lazy.nvim).

## Install

Packview uses Vim's native startup packages. It requires Vim9 script, jobs, timers, text properties, JSON support and Git on PATH. Tested on Windows Vim 9.2.1470.

Clone the repository into your package directory. The commands below use the planned GitHub repository name and will work once it is published.

**Windows (PowerShell)**

```powershell
git clone https://github.com/DanBradbury/packview.vim.git "$HOME/vimfiles/pack/local/start/packview.vim"
```

**Linux or macOS**

```sh
git clone https://github.com/DanBradbury/packview.vim.git ~/.vim/pack/local/start/packview.vim
```

If installing from the release zip, extract its `packview.vim` folder into the same `pack/local/start` directory. The file `plugin/packview.vim` should sit directly inside `packview.vim`.

Start Vim or gVim normally and run `:Packview`. Press **e** to edit your manifest. For a fresh setup, save this example and run `:PackviewInstall`.

```json
[
  {"repo": "tpope/vim-fugitive"},
  {"repo": "preservim/nerdtree", "commands": ["NERDTreeToggle"]}
]
```

Fugitive loads when installation finishes. NERDTree waits for `:NERDTreeToggle`. Reopen `:Packview` to inspect their state. Commit the manifest and its adjacent `.lock` file together to reproduce the setup with `:PackviewRestore`. Use a single manager for each plugin.

## Try the example on Windows

From the repository root, launch the [example vimrc](example/vimrc) in PowerShell:

```powershell
& 'C:/Program Files/Vim/vim.exe' -Nu ".\example\vimrc" +Packview
```

The dashboard opens in a separate Vim session. Its [example manifest](example/plugins.json) declares NERDTree, Fugitive, Vader and a disabled Goyo. Press **i** to install. Run `:NERDTreeToggle` and reopen `:Packview` to see its trigger and load time. The demo uses `~/packview-demo-data` and `~/packview-demo.lock.json`. Edit the example manifest to experiment with enabling and disabling plugins.

## Commands

| Command | Behavior |
|---|---|
| `:Packview` | Open the dashboard. Shows enabled, disabled, missing, waiting, loaded, error and restart information through the state, revision and trigger fields. |
| `:PackviewInstall` | Install enabled plugins. Reuse the lock wherever possible. Resolve a revision and create a lock entry for newly declared plugins. |
| `:PackviewUpdate [name ...]` | Resolve current revisions for the selected plugins, or all enabled plugins if no names are supplied. Apply explicit pins and update the lock. |
| `:PackviewRestore` | Install the revisions in the lock. Each enabled declaration needs a matching entry. |
| `:PackviewReload` | Reread the manifest and lock. Validate them before replacing existing load rules. |
| `:PackviewLoad name` | Load an installed, enabled plugin and its dependencies immediately. |

Install, update and restore run Git in a clean background Vim process. The dashboard reports the current plugin and completion or failure. Append `!` to these commands for a foreground operation that waits for completion and propagates errors to scripts. Git operations run sequentially within a sync.

The dashboard opens in its own tab. Use **j/k** to move between plugins and **Enter** to expand the source, revisions and dependencies inline. Click toolbar buttons when Vim mouse support is enabled, or use their displayed keys. **p** opens a load-time profile ordered slowest first, **1** returns to the grouped plugin list, and **?** opens the key guide. **R** restores locked revisions. **L** loads the selected plugin, **U** updates it, **u** updates all, **i** installs, **e** edits the manifest, **r** rereads it, and **q** closes the panel. Load time measures the package load itself. Dependencies have their own rows and timings. Scripts can inspect the same data with `packview#Status()`.

## Manifest

| Field | Meaning |
|---|---|
| `repo` | Required. GitHub `owner/repo`, HTTPS Git URL, or absolute path to a local Git repository. |
| `name` | Unique installation name, defaulting to the last path component without `.git`. Use this name in dependencies and commands. |
| `enabled` | Boolean, default true. Disabled plugins are skipped during sync and startup. |
| `lazy` | Boolean, default false. Set true for a dependency or plugin that should load exclusively on demand. |
| `commands` | Ex commands that trigger loading. The first invocation forwards arguments, bang, range and command modifiers. List every command you want available before first load. |
| `filetypes` | Exact Vim filetypes that trigger loading. Command and filetype triggers can coexist. |
| `depends` | List of declared plugin names. Dependencies load first. Missing dependencies, cycles, and enabled plugins depending on disabled ones are config errors. |
| `branch` | Follow this Git branch on update. The default follows the remote's HEAD. |
| `commit` | Pin a full 40-character Git commit instead of following a branch. After changing a pin, run `:PackviewUpdate name`. |

An enabled plugin with no triggers loads when the manager starts or when installation completes, unless marked lazy. Filetype loads rerun Vim's standard ftplugin and indent handlers for the current buffer. Plugins that need to observe the initial BufRead or their own initial FileType autocommands should load eagerly. Command aliases, custom completion, keymap triggers and post-install build hooks are outside the current implementation.

## Reproducibility and config reload

The default manifest is `~/vimfiles/packview.json` on Windows and `~/.vim/packview.json` on Unix. The lockfile sits beside it with a `.lock` suffix. Commit both files. On another machine, install Packview, copy the files and run `:PackviewRestore`. Portable manifests use repository URLs. Local paths must exist on the other machine. Fresh installs require the locked Git objects and any pinned submodules to remain available.

Set `g:packview_config`, `g:packview_lock` or `g:packview_root` before the manager loads to override the locations. Package data defaults to `packview-data` beside the editor's default manifest location. Use one data root per independent setup. Git credentials use the existing Git configuration. Command-line terminal prompting is disabled in the worker.

Packview checks out each revision into its own native optional package and activates it with `:packadd`. Updates stage checkouts before replacing the lock, so a failure later in a batch leaves the previous selection intact. Existing checked-out revisions remain available for rollback and running Vim sessions. Sync checks the HEAD and tracked changes of existing target checkouts. Failed syncs can leave complete, unselected checkouts in the data root. There is currently no automatic pruning.

To disable a plugin, set `"enabled": false`, save the manifest and run `:PackviewReload`. A waiting plugin loses its command triggers immediately. An already-loaded plugin shows **restart required**, as does a loaded plugin whose selected revision changes. Restarting applies the new selection cleanly. Vim plugins can register arbitrary commands, mappings, timers and autocommands, so Packview does not attempt a generic unload.

Concurrent syncs using the same lockfile are rejected. If a worker is forcibly terminated, verify that no sync is running before removing a leftover `.busy` directory next to the lockfile.

## Test

From this directory, run:

```powershell
python test/integration.py 'C:/Program Files/Vim/vim.exe'
```

The integration suite builds disposable Git repositories, runs isolated Vim processes, and tests installation, update, pinned restore, a background install, reload, filetype and command triggers, dependency order, the dashboard, failed updates and modified checkouts. It exercises the GitHub shorthand and remote resolution path offline using Git URL rewriting.

To also exercise real NERDTree and Fugitive installations, pass a directory containing their `nerdtree` and `vim-fugitive` checkouts as the second argument. The test copies their source files into disposable repositories.
