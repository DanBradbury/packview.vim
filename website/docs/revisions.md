# Lockfile and revisions

## Set up another machine

Sync your vimrc, install Packview, and run `:PackviewInstall`. Each machine generates its own `packview.lock` recording the revisions it selected. A fresh install takes the current tip of each plugin's branch unless you specify a `commit` in your vimrc.

Subsequent installs skip plugins whose locked checkout is already present. If a checkout is missing, Packview installs the locked revision. Run `:PackviewUpdate nerdtree` to update NERDTree on this machine. With the dashboard open, `:PackviewUpdate` applies confirmed updates to enabled plugins. With the dashboard closed, it checks all enabled plugins for new revisions. Use `:PackviewRestore` to reinstall the exact revisions already recorded locally.

The default lockfile is `~/vimfiles/packview.lock` on Windows and `~/.vim/packview.lock` on Unix. If you track that directory in a dotfiles repo, you can add `packview.lock` to its `.gitignore`. Set `g:packview_lock` to choose a different local path.

## How sync works

For remote plugins, Packview requests a partial clone with `--filter=blob:none`. Git fetches the files needed for the selected commit at checkout. For a repository on your filesystem, Packview creates an independent checkout from a Git bundle.

If the plugin ships a [`.packviewignore` file](./development.md#exclude-files-from-installs), Packview applies the rules from the selected commit before checking out files. A partial clone can then skip downloading excluded blobs when the server supports filtering. Local bundles still contain the full Git history. A missing or empty rules file gives you a full checkout.

Packview checks out each revision into its own native optional package and activates it with `:packadd`. Updates stage checkouts before replacing the lock, so a failure later in a batch leaves the previous selection intact. Existing checked-out revisions remain available for rollback and running Vim sessions. Update and restore check the HEAD and tracked changes of existing target checkouts. Failed syncs can leave complete, unselected checkouts in the data root. There is currently no automatic pruning.

Concurrent syncs using the same lockfile are rejected. If a worker is forcibly terminated, verify that no sync is running before removing a leftover `.busy` directory next to the lockfile.
