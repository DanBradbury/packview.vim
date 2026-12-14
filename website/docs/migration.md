# Adopt an existing setup

Open `:Packview` with your usual vimrc. **Discovered** lists native `start` and `opt` packages you can adopt from Vim's `packpath`, along with declarations from vim-plug or Vundle. Packages in `$VIMRUNTIME/pack/dist` appear under **Bundled with Vim**. Press **Enter** on a row to see its directory.

1. Press **Space** to mark the plugins you want, then **m** to review them together. For a single plugin, press **m** on its row.
2. Review the generated vimrc block and the commit for each plugin. Packview reads the installed Git checkout's `HEAD`. For a ZIP installation, supply the source repository and the full commit you installed. Press **q** to cancel the review.
3. Press **a** to record the reviewed revisions in the lockfile and append the declarations to your vimrc buffer. Save the vimrc with `:write`. The captured revisions go in the lockfile, so ordinary declarations can still receive updates.
4. Comment out the old `Plug` or `Plugin` declarations. For a native package, move the old directory outside `pack/*/{start,opt}`. Restart Vim and run `:PackviewInstall`. It reuses the revisions recorded during adoption. Keep the old checkout until you have verified the managed plugin.

A vim-plug `on` command such as `NERDTreeToggle` carries over as a command trigger. Native `opt` packages stay on demand. Use `:PackviewLoad name` for plugins you previously loaded with `:packadd`. Tags, build hooks, mapping triggers, and custom runtime directories need manual review. Local edits must be committed or set aside first, and the source repository must contain the revision you adopt.
