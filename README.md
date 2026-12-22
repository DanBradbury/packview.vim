<h4 align="center">
  <a href="https://danbradbury.github.io/packview.vim/installation/">Install</a>
  -
  <a href="https://danbradbury.github.io/packview.vim/configuration/">Configure</a>
  -
  <a href="https://danbradbury.github.io/packview.vim/migration/">Migrate</a>
  -
  <a href="https://danbradbury.github.io/packview.vim/">Docs</a>
</h4>

<div align="center">
  <img alt="Packview logo" width="150" src="assets/logo.svg" />
  <h1>packview.vim</h1>
</div>

<p align="center">
  <a href="https://www.vim.org" target="_blank"><img src="https://img.shields.io/badge/Vim-9.2%2B-019733?style=flat-square&logo=vim&logoColor=ffffff" alt="Requires Vim 9.2 or later" /></a>
</p>

**Packview** is a modern plugin manager for mainline Vim.

Open `:Packview` to check for new versions of Packview itself. Press **S** or run `:PackviewSelfUpdate` to update, then restart Vim. [Upgrading from an older version?](website/docs/installation.mdx#update-packview)

![The Packview dashboard listing loaded plugins with their load times](assets/screenshot.png)

## Features
- 📦 Manage all your plugins wih a powerful UI
- 📊 Profiling of loaded plugins
- 💻 [Reload a plugin](website/docs/development.md#reload-a-plugin) with `:PackviewReload name` while developing
- 🧩 Dependency sequencing
- 🔄 Async execution (install, update, restore)
- 🔒 Lockfile `packview.lock` to track installed plugins
- 🔎 Automatically check for updates
- 📋 Commit, branch, tag, and version support
