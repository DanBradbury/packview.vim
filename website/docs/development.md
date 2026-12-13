# Develop a plugin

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

## Try the example vimrc

From the repository root, launch the [example vimrc](https://github.com/DanBradbury/packview.vim/blob/main/example/vimrc) in PowerShell:

```powershell
& 'C:/Program Files/Vim/vim.exe' -Nu ".\example\vimrc" +Packview
```

The dashboard opens in a separate Vim session. The example vimrc declares NERDTree, Fugitive, Vader and a disabled Goyo. Press **i** to install. Run `:NERDTreeToggle` and reopen `:Packview` to see its trigger and load time. The demo uses `~/packview-demo-data` and `~/packview-demo.lock.json`. Edit the example vimrc and restart to experiment with enabling and disabling plugins.
