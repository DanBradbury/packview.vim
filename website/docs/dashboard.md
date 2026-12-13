# Dashboard and commands

| Command | Behavior |
|---|---|
| `:Packview` | Open the dashboard. Shows enabled, disabled, missing, waiting, loaded, error and restart information through the state, revision and trigger fields. |
| `:PackviewInstall` | Install enabled plugins. Reuse the lock wherever possible. Resolve a revision and create a lock entry for newly declared plugins. |
| `:PackviewUpdate [name ...]` | Resolve current revisions for the selected plugins, or all enabled plugins if no names are supplied. Apply explicit pins and update the lock. |
| `:PackviewRestore` | Install the revisions in the lock. Each enabled declaration needs a matching entry. |
| `:PackviewReload` | Read the current declarations and lock. Validate them before replacing existing load rules. |
| `:PackviewLoad name` | Load an installed, enabled plugin and its dependencies immediately. |

Install, update and restore run Git in a clean background Vim process. The dashboard reports the current plugin and completion or failure. Append `!` to these commands for a foreground operation that waits for completion and propagates errors to scripts. Git operations run sequentially within a sync.

## Navigate the dashboard

Open `:Packview` in its own tab. Move with **j/k** and press **Enter** to expand a row with its source, revision, and dependencies. You can also click the toolbar with Vim mouse support enabled.

| Key | Action |
| --- | --- |
| `i` | Install enabled plugins |
| `U` / `u` | Update the selected plugin / all enabled plugins |
| `R` | Restore locked revisions |
| `L` | Load the selected plugin |
| `o` | Open the selected repository on GitHub |
| `e` / `r` | Edit configuration / reload evaluated declarations |
| `p` / `1` | Open the load-time profile / return to the plugin list |
| `?` / `q` | Show the key guide / close the dashboard |

The profile orders plugins by load time, slowest first. Each dependency has its own timing. Use `packview#Status()` to read these values from Vimscript.

## Disable a plugin

In `:Packview`, put the cursor on a managed plugin and press **d** to disable it. Press **d** again to re-enable it. Packview remembers the choice in a `.disabled` file beside the lockfile (for example, `packview.lock.disabled`). A waiting plugin loses its command and filetype triggers immediately. An already-loaded plugin shows **Restart required** because its commands, mappings, timers and autocommands can remain active until Vim exits. On the next launch Packview skips it entirely.

Disable enabled dependents first, and re-enable their dependencies first. If the declaration itself sets `enabled` to false, edit the declaration to enable it. For plugins in **Discovered**, use **m** to start adoption before managing them with **d**.

## Clean up undeclared plugins

After removing a declaration and restarting Vim, look under **Discovered · undeclared Packview installs**. Press **C** or click **Clean (C)** to review all undeclared installs together. The prompt lists each plugin and its checkout count. To uninstall a single plugin, select it and press **x**. Type **y** to delete all of its checkouts in the Packview data directory, including local changes. Packview keeps the recorded revision in the lockfile so adding the declaration again can restore that version.
