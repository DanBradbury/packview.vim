# Dashboard and commands

| Command | Behavior |
|---|---|
| `:Packview` | Open the dashboard. Shows enabled, disabled, missing, waiting, loaded, error and restart information through the state, revision and trigger fields. |
| `:PackviewInstall` | Install only missing enabled plugins. Reuse the locked revision when available. Skip installed plugins, including those waiting to load. |
| `:PackviewUpdate [name ...]` | Update the named plugins. With no names, update enabled plugins marked **updates available** while the dashboard is open, or resolve all enabled plugins when it is closed. |
| `:PackviewSelfUpdate` | [Update Packview itself](./installation.mdx#update-packview) from its Git upstream. Restart Vim after the update. Append `!` to wait for completion and propagate errors. |
| `:PackviewRestore` | Install the revisions in the lock. Each enabled declaration needs a matching entry. |
| `:PackviewReload` | Read the current declarations and lock. Validate them before replacing existing load rules. |
| `:PackviewReload name` | [Rerun one plugin's scripts](./development.md#reload-a-plugin) or load it if it is waiting. Use Tab to complete the name. |
| `:PackviewLoad name` | Load an installed, enabled plugin and its dependencies immediately. |

Install, update and restore run Git in a clean background Vim process. The dashboard reports the current plugin and completion or failure. Append `!` to these commands for a foreground operation that waits for completion and propagates errors to scripts. Git operations run sequentially within a sync.

## Navigate the dashboard

Open `:Packview` in its own tab. Use **j/k** to move between group headings and plugins. Press **Enter** on a heading or click it to collapse (▸) or expand (▾) the group. Counts stay visible, and reopening a group restores its marks and expanded details. Groups stay collapsed across redraws and page changes until you close the dashboard.

On a plugin row, **Enter** toggles details including source, revision, and dependencies. With Vim mouse support enabled, click a plugin to select it or a toolbar button to run its action.

The **Colorschemes** section groups loaded and waiting plugins that provide `colors/*.vim` files. A **current** badge shows the matching Vim colorscheme name. Press **Enter** to see every scheme the plugin provides. Disabled plugins, errors and plugins that require a restart stay in their status sections with a colorscheme label.

Opening the dashboard checks Packview itself in the background. The **Packview update available (S)** notice shows the latest upstream commit. Click the notice or press **S** to update the manager. **U** and `:PackviewUpdate` only update plugins.

The dashboard also checks installed Packview-managed plugins, including disabled installs. Up to four workers check plugins in parallel. When all plugin checks succeed and no plugin updates are available, the dashboard shows **All plugins up-to-date**. A failed check is marked on the affected plugin.

Each check follows the plugin’s configured branch, default branch, or commit pin. A plugin with a different target revision shows **updates available** and up to five incoming commits with their short hashes, subjects, and ages. Press **u** on an enabled plugin or one of its commits to update it. Dev folders and plugins discovered outside Packview are excluded.

| Key | Action |
| --- | --- |
| `I` | Install missing enabled plugins |
| `U` / `u` | Apply available updates to enabled plugins after the check finishes / update the selected plugin |
| `S` | Update Packview itself |
| `R` | Restore locked revisions |
| `L` | Load the selected plugin |
| `o` | Open the selected repository on GitHub |
| `Space` / `A` | Mark or unmark one managed plugin / all plugins in its section |
| `d` | Disable or enable the marked plugins in the current section, or the current plugin if none are marked |
| `x` | Review uninstalling the marked disabled plugins, the current disabled plugin, or an undeclared install |
| `e` / `E` | Edit configuration / reload evaluated declarations |
| `P` / `1` | Open the load-time profile / return to the plugin list |
| `?` / `q` | Show the key guide / close the dashboard |

The profile orders plugins by load time, slowest first. Each dependency has its own timing. Use `packview#Status()` to read these values from Vimscript.

## Disable, enable or uninstall plugins

In `:Packview`, put the cursor on a managed plugin and press **d** to disable it. Press **d** again to re-enable it. Packview remembers the choice in a `.disabled` file beside the lockfile (for example, `packview.lock.disabled`). A waiting plugin loses its command and filetype triggers immediately. An already-loaded plugin shows **Restart required** because its commands, mappings, timers and autocommands can remain active until Vim exits. On the next launch Packview skips it entirely.

In **Loaded**, **Waiting**, **Missing**, **Colorschemes** or **Disabled**, press **Space** on individual rows or **A** anywhere in the section to select all. Press **A** again to clear a fully selected section. Press **d** to apply the change to the marked plugins in that section. You can disable a dependency and its dependents together. Packview checks the entire change before saving it. If a declaration sets `enabled` to false, edit the declaration to enable it.

In **Disabled**, press **x** to review and confirm removal of the selected plugins’ installed revisions, including local changes. The declarations, disabled settings and locked revisions stay available. To reinstall, re-enable the plugins with **d** and press **I**.

## Clean up undeclared plugins

After removing a declaration and restarting Vim, look under **Discovered · undeclared Packview installs**. Press **C** or click **Clean (C)** to review all undeclared installs together. The prompt lists each plugin and its checkout count. To uninstall a single plugin, select it and press **x**. Type **y** to delete all of its checkouts in the Packview data directory, including local changes. Packview keeps the recorded revision in the lockfile so adding the declaration again can restore that version.
