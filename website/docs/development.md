# Develop a plugin

Tell Packview where your checkouts live, then flag the plugin you are working on.

```vim
let g:packview_dev_path = '~/Documents/GitHub'
let g:packview_plugins = [
      \ {'repo': 'DanBradbury/tokyonight.vim', 'dev': v:true},
      \ ]
```

In a JSON manifest the field is `"dev": true`. Restart Vim to switch to the working folder. Packview loads `g:packview_dev_path` + plugin name as it is on disk, uncommitted edits included.

- The dashboard shows **dev** after the load trigger. Packview checks Git status in the background when you open the dashboard. Git checkouts show **clean** or **modified** and the branch when space allows. Reopen the dashboard to refresh those details. Press **Enter** to see the folder, full branch name and source. The inactive lock entry shows which revision Packview keeps for when you turn dev mode off.
- Install, update and restore skip dev plugins and never write to your folder. Their lock entries are kept.
- If the folder is missing, Packview reports an error. It does not fall back to the installed copy.
- Help tags are not generated. Run `:helptags` on the folder's `doc` directory if you need them.

When you are done, push your work, remove `dev` and run `:PackviewUpdate name`.

## Reload a plugin

Save your changes and run `:PackviewReload my-plugin`. Use the name shown in the dashboard. Tab completes enabled names. If you changed a plugin setting in your vimrc, execute the new setting in Vim first.

For both installed and dev plugins, Packview reruns previously sourced files under `autoload/`, then `plugin/**/*.vim` and `after/plugin/**/*.vim`. A waiting plugin loads normally with its dependencies. Reloading an active plugin leaves its dependencies alone. If a reload fails, fix the script and run the command again.

Vim keeps existing state. If a script checks `g:loaded_example` and exits early, clear that specific guard with `:unlet! g:loaded_example` before reloading. Use `command!` for replaceable commands and clear your own autocommand groups before registering handlers again. Restart Vim to switch revisions or folders, or when you need to clear old mappings, timers or buffer-local state. Filetype scripts and colorschemes need their own refresh.

With no name, `:PackviewReload` rereads Packview declarations and the lockfile. Neither form sources your vimrc.

## Try the example vimrc

From the repository root, launch the [example vimrc](https://github.com/DanBradbury/packview.vim/blob/main/example/vimrc) in PowerShell:

```powershell
& 'C:/Program Files/Vim/vim.exe' -Nu ".\example\vimrc" +Packview
```

The dashboard opens in a separate Vim session. The example vimrc declares NERDTree, Fugitive, Vader and a disabled Goyo. Press **i** to install. Run `:NERDTreeToggle` and reopen `:Packview` to see its trigger and load time. The demo uses `~/packview-demo-data` and `~/packview-demo.lock.json`. Edit the example vimrc and restart to experiment with enabling and disabling plugins.

## Exclude files from installs

Commit a regular file named `.packviewignore` at the repository root to leave development files out of new Packview installs. For example, you can omit a test suite and most screenshots while keeping one image used at runtime.

```gitignore
/test/
/benchmark/
/.github/
/assets/*
!/assets/icon.png
/professor.yml
```

Use one Git ignore pattern per line. A leading `/` anchors a pattern at the repository root. A trailing `/` matches a directory. Blank lines and lines starting with `#` are skipped. Prefix a later rule with `!` to keep a match. When keeping a file inside a directory, exclude the contents with `/assets/*` so Git can still traverse the directory.

Packview uses Git's non-cone sparse checkout. Keep runtime dependencies, licenses and Vim help files available. To exclude a whole submodule, use its path without a trailing slash, such as `/vendor/test-library`. Keep `.gitmodules` if your plugin needs any submodules. Included submodules install recursively.

Rules follow the locked revision. Updates and fresh restores use the file from that revision. Packview leaves existing checkouts, dev folders and the source repository alone. A plain Git clone still includes every tracked file.
