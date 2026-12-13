<div align="center">
  <img alt="Packview logo" width="120" src="assets/logo.svg" />
  <h1>packview.vim</h1>
</div>

<p align="center">
  <a href="https://www.vim.org" target="_blank"><img src="https://img.shields.io/badge/Vim-9.2%2B-019733?style=flat-square&logo=vim&logoColor=ffffff" alt="Requires Vim 9.2 or later" /></a>
</p>

**Packview** is a plugin manager for mainline Vim, written in Vim9 script. Declare plugins in your vimrc and use `:Packview` to inspect what actually loaded in this Vim process. The interface takes inspiration from [vim-plug](https://github.com/junegunn/vim-plug) and [lazy.nvim](https://github.com/folke/lazy.nvim).

![The Packview dashboard listing loaded plugins with their load times](assets/screenshot.png)

## Install

Packview uses Vim's native startup packages. It requires Vim9+

Clone the repository into your package directory.

**Windows (PowerShell)**

```powershell
git clone https://github.com/DanBradbury/packview.vim.git "$HOME/vimfiles/pack/local/start/packview.vim"
```

**Linux or macOS**

```sh
git clone https://github.com/DanBradbury/packview.vim.git ~/.vim/pack/local/start/packview.vim
```

Add your plugins to your vimrc. Restart Vim and run `:PackviewInstall`.

```vim
let g:packview_plugins = [
      \ {'repo': 'tpope/vim-fugitive'},
      \ {'repo': 'preservim/nerdtree', 'commands': ['NERDTreeToggle']},
      \ ]

nnoremap <Leader>n :NERDTreeToggle<CR>
```

Fugitive loads when installation finishes. NERDTree loads on the first `:NERDTreeToggle`. Open `:Packview` to inspect them.

## Set up another machine

Sync your vimrc, install Packview, and run `:PackviewInstall`. Each machine generates its own `packview.lock` recording the revisions it selected. A fresh install takes the current tip of each plugin's branch unless you specify a `commit` in your vimrc.

Subsequent installs reuse those local revisions. Run `:PackviewUpdate nerdtree` to update NERDTree on this machine, or `:PackviewUpdate` to update all enabled plugins. Use `:PackviewRestore` to reinstall the exact revisions already recorded locally.

The default lockfile is `~/vimfiles/packview.lock` on Windows and `~/.vim/packview.lock` on Unix. If you track that directory in a dotfiles repo, you can add `packview.lock` to its `.gitignore`. Set `g:packview_lock` to choose a different local path.

## Adopt an existing setup

Open `:Packview` with your usual vimrc. **Discovered** lists native `start` and `opt` packages on Vim's `packpath` and declarations from vim-plug or Vundle. Press **Enter** for the directory.

1. Press **Space** to mark the plugins you want, then **m** to review them together. For a single plugin, press **m** on its row.
2. Review the generated vimrc block and the commit for each plugin. Packview reads the installed Git checkout's `HEAD`. For a ZIP installation, supply the source repository and the full commit you installed. Press **q** to cancel the review.
3. Press **a** to record the reviewed revisions in the lockfile and append the declarations to your vimrc buffer. Save the vimrc with `:write`. The captured revisions go in the lockfile, so ordinary declarations can still receive updates.
4. Comment out the old `Plug` or `Plugin` declarations. For a native package, move the old directory outside `pack/*/{start,opt}`. Restart Vim and run `:PackviewInstall`. It reuses the revisions recorded during adoption. Keep the old checkout until you have verified the managed plugin.

A vim-plug `on` command such as `NERDTreeToggle` carries over as a command trigger. Native `opt` packages stay on demand. Use `:PackviewLoad name` for plugins you previously loaded with `:packadd`. Tags, build hooks, mapping triggers, and custom runtime directories need manual review. Local edits must be committed or set aside first, and the source repository must contain the revision you adopt.

## Try the example on Windows

From the repository root, launch the [example vimrc](example/vimrc) in PowerShell:

```powershell
& 'C:/Program Files/Vim/vim.exe' -Nu ".\example\vimrc" +Packview
```

The dashboard opens in a separate Vim session. The example vimrc declares NERDTree, Fugitive, Vader and a disabled Goyo. Press **i** to install. Run `:NERDTreeToggle` and reopen `:Packview` to see its trigger and load time. The demo uses `~/packview-demo-data` and `~/packview-demo.lock.json`. Edit the example vimrc and restart to experiment with enabling and disabling plugins.

## Commands

| Command | Behavior |
|---|---|
| `:Packview` | Open the dashboard. Shows enabled, disabled, missing, waiting, loaded, error and restart information through the state, revision and trigger fields. |
| `:PackviewInstall` | Install enabled plugins. Reuse the lock wherever possible. Resolve a revision and create a lock entry for newly declared plugins. |
| `:PackviewUpdate [name ...]` | Resolve current revisions for the selected plugins, or all enabled plugins if no names are supplied. Apply explicit pins and update the lock. |
| `:PackviewRestore` | Install the revisions in the lock. Each enabled declaration needs a matching entry. |
| `:PackviewReload` | Read the current declarations and lock. Validate them before replacing existing load rules. |
| `:PackviewLoad name` | Load an installed, enabled plugin and its dependencies immediately. |

Install, update and restore run Git in a clean background Vim process. The dashboard reports the current plugin and completion or failure. Append `!` to these commands for a foreground operation that waits for completion and propagates errors to scripts. Git operations run sequentially within a sync.

The dashboard opens in its own tab. Use **j/k** to move between plugins and **Enter** to expand the source, revisions and dependencies inline. Press **o** to open the selected plugin's GitHub repository in your default browser. Click toolbar buttons when Vim mouse support is enabled, or use their displayed keys. **p** opens a load-time profile ordered slowest first, **1** returns to the grouped plugin list, and **?** opens the key guide. **R** restores locked revisions. **L** loads the selected plugin, **U** updates it, **u** updates all, **i** installs, **e** edits the configuration, **r** reloads the current declarations, and **q** closes the panel. Load time measures the package load itself. Dependencies have their own rows and timings. Scripts can inspect the same data with `packview#Status()`.

## Plugin declaration fields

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
| `dev` | Boolean, default false. Load your own working folder in place of the installed copy. See [Develop a plugin](#develop-a-plugin). |

An enabled plugin with no triggers loads when the manager starts or when installation completes, unless marked lazy. Filetype loads rerun Vim's standard ftplugin and indent handlers for the current buffer. Plugins that need to observe the initial BufRead or their own initial FileType autocommands should load eagerly. Command aliases, custom completion, keymap triggers and post-install build hooks are outside the current implementation.

## Develop a plugin

Tell Packview where your checkouts live, then flag the plugin you are working on.

```vim
let g:packview_dev_path = '~/Documents/GitHub'
let g:packview_plugins = [
      \ {'repo': 'DanBradbury/tokyonight.vim', 'dev': v:true},
      \ ]
```

In a JSON manifest the field is `"dev": true`. Restart Vim. Packview loads `g:packview_dev_path` + plugin name as it is on disk, uncommitted edits included. Edit, restart, repeat.

- The dashboard marks the plugin **dev** and shows its folder, branch and whether it has uncommitted changes.
- Install, update and restore skip dev plugins and never write to your folder. Their lock entries are kept.
- If the folder is missing, Packview reports an error. It does not fall back to the installed copy.
- Help tags are not generated. Run `:helptags` on the folder's `doc` directory if you need them.

When you are done, push your work, remove `dev` and run `:PackviewUpdate name`.

## Reproducibility and config reload

Packview reads `g:packview_plugins` after Vim has evaluated your vimrc. Restart after editing the vimrc, or evaluate the updated list yourself and run `:PackviewReload`. Background operations take a snapshot of the evaluated list, including machine-specific choices.

Existing JSON configurations still work. When `g:packview_plugins` is unset, Packview reads `g:packview_config` or an existing `packview.json` in the default Vim directory, and uses its adjacent `.lock` file. The [JSON example](example/plugins.json) shows the same fields. In JSON mode **m** drafts an entry for the selected plugin in the manifest. To switch, put the declarations in your vimrc, restart Vim and run `:PackviewInstall`. To reuse the revisions already selected on this machine, set `g:packview_lock` to the existing lockfile before restarting. A defined vimrc list, including an empty one, takes precedence.

Set `g:packview_root` to override the package data directory. The default is `packview-data` inside `~/vimfiles` on Windows or `~/.vim` on Unix. Use one data root per independent setup. Use repository URLs for portable declarations. Absolute local paths must also exist on the other machine.

Packview checks out each revision into its own native optional package and activates it with `:packadd`. Updates stage checkouts before replacing the lock, so a failure later in a batch leaves the previous selection intact. Existing checked-out revisions remain available for rollback and running Vim sessions. Sync checks the HEAD and tracked changes of existing target checkouts. Failed syncs can leave complete, unselected checkouts in the data root. There is currently no automatic pruning.

After removing a declaration and restarting Vim, look under **Discovered · undeclared Packview installs**. Press **C** or click **Clean (C)** to review all undeclared installs together. The prompt lists each plugin and its checkout count. To uninstall a single plugin, select it and press **x**. Type **y** to delete all of its checkouts in the Packview data directory, including local changes. Packview keeps the recorded revision in the lockfile so adding the declaration again can restore that version.

In `:Packview`, put the cursor on a managed plugin and press **d** to disable it. Press **d** again to re-enable it. Packview remembers the choice in a `.disabled` file beside the lockfile (for example, `packview.lock.disabled`). A waiting plugin loses its command and filetype triggers immediately. An already-loaded plugin shows **Restart required** because its commands, mappings, timers and autocommands can remain active until Vim exits. On the next launch Packview skips it entirely.

Disable enabled dependents first, and re-enable their dependencies first. If the declaration itself sets `enabled` to false, edit the declaration to enable it. For plugins in **Discovered**, use **m** to start adoption before managing them with **d**.

Concurrent syncs using the same lockfile are rejected. If a worker is forcibly terminated, verify that no sync is running before removing a leftover `.busy` directory next to the lockfile.

## Test

From this directory, run:

```powershell
python test/integration.py 'C:/Program Files/Vim/vim.exe'
```

The integration suite builds disposable Git repositories, runs isolated Vim processes, and tests installation, update, pinned restore, a background install, reload, filetype and command triggers, dependency order, the dashboard, failed updates and modified checkouts. It exercises the GitHub shorthand and remote resolution path offline using Git URL rewriting.

To also exercise real NERDTree and Fugitive installations, pass a directory containing their `nerdtree` and `vim-fugitive` checkouts as the second argument. The test copies their source files into disposable repositories.

## Credits

The logo includes the [Vim logo](https://commons.wikimedia.org/wiki/File:Vimlogo.svg), reworked in SVG by Wikimedia Commons user D0ktorz and licensed under the [GNU GPL](https://www.gnu.org/licenses/gpl.html). The Packview logo that combines it with the box is available under the same license.
