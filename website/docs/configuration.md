# Plugin configuration

Packview reads `g:packview_plugins` after Vim has evaluated your vimrc. Restart after editing the vimrc, or evaluate the updated list yourself and run `:PackviewReload`. Background operations take a snapshot of the evaluated list, including machine-specific choices.

Existing JSON configurations still work. When `g:packview_plugins` is unset, Packview reads `g:packview_config` or an existing `packview.json` in the default Vim directory, and uses its adjacent `.lock` file. The [JSON example](https://github.com/DanBradbury/packview.vim/blob/main/example/plugins.json) shows the same fields. In JSON mode **m** drafts an entry for the selected plugin in the manifest. To switch, put the declarations in your vimrc, restart Vim and run `:PackviewInstall`. To reuse the revisions already selected on this machine, set `g:packview_lock` to the existing lockfile before restarting. A defined vimrc list, including an empty one, takes precedence.

Set `g:packview_root` to override the package data directory. The default is `packview-data` inside `~/vimfiles` on Windows or `~/.vim` on Unix. Use one data root per independent setup. Use repository URLs for portable declarations. Absolute local paths must also exist on the other machine.

## Declaration fields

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
| `commit` | Pin a full Git commit ID (40 hex characters for SHA-1 or 64 for SHA-256). After changing a pin, run `:PackviewUpdate name`. |
| `dev` | Boolean, default false. Load your own working folder in place of the installed copy. See [Develop a plugin](./development.md). |

An enabled plugin with no triggers loads when the manager starts or when installation completes, unless marked lazy. Filetype loads rerun Vim's standard ftplugin and indent handlers for the current buffer. Plugins that need to observe the initial BufRead or their own initial FileType autocommands should load eagerly. Command aliases, custom completion, keymap triggers and post-install build hooks are outside the current implementation.

## Colorschemes in your vimrc

On macOS and Linux, install the theme with `:PackviewInstall` before adding `colorscheme tokyonight` (or your theme's name) to your vimrc. If the theme was already installed when you upgraded Packview, run `:PackviewInstall` once and restart Vim.

Vim looks for colorschemes before it loads Packview. For each enabled, managed checkout with a `colors/` directory, Packview links the locked revision into `~/.vim/pack/packview/opt/pv-color-<name>`. Vim can find the theme there without running the plugin's startup scripts. Dev folders are excluded.

Install, update, restore, dashboard toggles and uninstall refresh these links. After editing declarations by hand, run `:PackviewInstall` to refresh them. Leave the generated links out of your dotfiles repository.
