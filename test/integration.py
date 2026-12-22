"""Exercise the manager against local Git repos with a clean console Vim."""
import json
import os
from pathlib import Path
import subprocess
import sys
import stat
import shutil
import uuid
import tempfile

PROJECT = Path(__file__).resolve().parents[1]
VIM = sys.argv[1] if len(sys.argv) > 1 else "vim"


def git(repo, *args):
    return subprocess.check_output(
        ["git", "-c", "user.name=Packview test", "-c", "user.email=test@example.invalid",
         "-C", str(repo), *args], text=True).strip()


def version(repo, script):
    (repo / "plugin").mkdir(exist_ok=True)
    (repo / "plugin" / "fixture.vim").write_text(script + "\n", encoding="utf-8")
    git(repo, "add", ".")
    git(repo, "commit", "-qm", "fixture")
    return git(repo, "rev-parse", "HEAD")


def run(work, script, root='installed packages', vimrc=None, project=PROJECT):
    check = work / "check.vim"
    error = work / "error.txt"
    error.unlink(missing_ok=True)
    check.write_text("""set nocompatible nomore
let g:packview_check_self = v:false
execute 'set runtimepath^=' . fnameescape($PV_PROJECT)
if empty($PV_VIMRC)
    let g:packview_config = $PV_WORK . '/manifest.json'
endif
let g:packview_root = $PV_WORK . '/' . $PV_ROOT
try
runtime plugin/packview.vim
""" + script + """
    if !empty(v:errors) | throw join(v:errors, "\\n") | endif
catch
    call writefile([v:throwpoint, v:exception], $PV_WORK . '/error.txt')
    cquit 1
endtry
qa!
""", encoding="utf-8")
    proc = subprocess.run([VIM, "-Nu", str(vimrc or "NONE"), "-U", "NONE", "-i", "NONE",
                           "-n", "-es", "-S", str(check)], timeout=90,
                          env=dict(os.environ, PV_WORK=work.as_posix(),
                                   PV_ROOT=root, PV_PROJECT=project.as_posix(), PV_VIMRC=str(vimrc or ""),
                                   MYVIMRC="", HOME=str(work), USERPROFILE=str(work)))
    if proc.returncode or error.exists():
        raise RuntimeError(error.read_text() if error.exists() else proc.returncode)


def self_update(work):
    source = work / "upstream"
    source.mkdir(parents=True)
    git(source, "init", "-qb", "stable")
    git(source, "config", "uploadpack.allowFilter", "true")
    for folder in ("autoload", "plugin"):
        shutil.copytree(PROJECT / folder, source / folder)
    (source / "test").mkdir()
    (source / "test" / "excluded").touch()
    first = version(source, '" original')
    install = work / "custom manager"
    git(work, "clone", "-qo", "fork", "--filter=blob:none", "--sparse", source.as_uri(), str(install))
    git(install, "sparse-checkout", "set", "--no-cone", "/*", "!/test/")
    git(install, "branch", "another")
    git(install, "branch", "-m", "local")
    latest = version(source, '" incoming')
    check = """unlet g:packview_check_self
function! WaitForManager() abort
    let start = reltime()
    while search('Checking Packview\\|Updating Packview', 'nw') && reltimefloat(reltime(start)) < 10
        sleep 20m
    endwhile
endfunction
Packview
call WaitForManager()
call assert_match('Packview update available (S).*fixture', join(getline(1, '$')))
"""
    run(work, check + """normal U
call assert_match('no confirmed updates', execute('messages'))
""", project=install)
    assert git(install, "rev-parse", "HEAD") == first
    script = install / "plugin" / "fixture.vim"
    script.write_text('" user edit')
    run(work, check + """call search('Packview update available', 'w')
call packview#Activate(v:false)
call WaitForManager()
call assert_match('Packview update failed: .*local changes', join(getline(1, '$')))
""", project=install)
    assert script.read_text() == '" user edit'
    git(install, "restore", "plugin/fixture.vim")
    run(work, check + """normal S
call WaitForManager()
call assert_match('Packview updated to .*Restart Vim', join(getline(1, '$')))
Packview
call assert_equal(0, search('Packview update available', 'nw'))
call assert_true(search('Restart Vim', 'nw') > 0)
""", project=install)
    assert git(install, "rev-parse", "HEAD") == latest
    assert not (install / "test").exists()
    assert not (work / "manifest.json.lock").exists()
    run(work, """unlet g:packview_check_self
Packview
PackviewSelfUpdate!
sleep 100m
call assert_match('Packview is up to date', join(getline(1, '$')))
call assert_match('Packview is up to date', execute('messages'))""", project=install)
    latest = version(source, '" another update')
    run(work, """PackviewSelfUpdate!
call assert_match('Restart Vim', execute('messages'))""", project=install)
    assert git(install, "rev-parse", "HEAD") == latest
    local = version(install, '" local commit')
    version(source, '" conflicting update')
    run(work, """try
    PackviewSelfUpdate!
    call assert_report('Expected diverged manager rejection')
catch /diverged/
endtry""", project=install)
    assert git(install, "rev-parse", "HEAD") == local
    git(install, "checkout", "-q", "--detach")
    run(work, """try
    PackviewSelfUpdate!
    call assert_report('Expected detached manager rejection')
catch /tracking a remote branch/
endtry""", project=install)
    # A vendored copy must never try to update its enclosing dotfiles repo.
    vendored = install / "vendored"
    for folder in ("autoload", "plugin"):
        shutil.copytree(install / folder, vendored / folder)
    run(work, """unlet g:packview_check_self
Packview
call assert_equal(0, search('Checking Packview', 'nw'))
try
    PackviewSelfUpdate!
    call assert_report('Expected non-Git manager rejection')
catch /requires a Git clone/
endtry""", project=vendored)
    print("Passed manager update checks, sparse fast-forward and local change protection.")


def declaration_names(work):
    work.mkdir()
    run(work, """let &packpath = $PV_WORK
let entries = [{'repo': 'fixture/Zed'}, {'repo': 'fixture/alpha'}]
call writefile([json_encode(entries)], g:packview_config)
PackviewReload
for name in ['Zed', 'zED']
    call writefile([json_encode(entries + [{'repo': 'other/' . name}])], g:packview_config)
    try
        PackviewReload
        call assert_report('Expected duplicate name rejection')
    catch /Duplicate or invalid plugin name/
    endtry
    call assert_equal(['Zed', 'alpha'], map(packview#Status(), 'v:val.name'))
endfor""")


def discovery(work):
    work.mkdir()
    opener = work / "autoload" / "dist" / "vim9.vim"
    opener.parent.mkdir(parents=True)
    opener.write_text("function! dist#vim9#Open(url) abort\n"
                      "    let g:opened_repo = a:url\nendfunction\n", encoding="utf-8")
    packages = work / "pack" / "dist"
    runtime = work / "runtime"
    (runtime / "pack" / "dist" / "opt" / "shared").mkdir(parents=True)
    (packages / "start" / "shared").mkdir(parents=True)
    optional = packages / "opt" / "shared"
    optional.mkdir(parents=True)
    git(optional, "init", "-qb", "main")
    version(optional, "command! TreeToggle let g:tree_toggled = 1")
    git(optional, "remote", "add", "origin", "https://github.com/fixture/shared.git")
    run(work, """let $VIMRUNTIME = $PV_WORK . '/runtime'
let &packpath = $PV_WORK . ',' . $PV_WORK . ',' . $VIMRUNTIME
let g:plugs = {'tree': {'uri': 'https://git::@github.com/fixture/tree.git',
    \\ 'dir': $PV_WORK . '/plugged/tree', 'on': 'TreeToggle', 'for': ['tree']},
    \\ 'built': {'uri': 'https://example.org/built.git', 'dir': $PV_WORK . '/plugged/built', 'do': 'make'}}
let g:vundle#bundles = [{'name': 'sample', 'uri': 'https://github.com/fixture/sample.git',
    \\ 'rtpath': $PV_WORK . '/bundle/sample'}]
Packview
execute 'source ' . fnameescape($PV_WORK . '/autoload/dist/vim9.vim')
call assert_equal(6, len(packview#Status()))
call assert_equal(1, len(filter(packview#Status(), 'v:val.state ==# "bundled"')))
call assert_true(search('Bundled with Vim  (1)') > 0)
call assert_true(search('shared .*native opt', 'W') > 0)
call packview#Row('details')
call assert_match('runtime[/\\\\]pack[/\\\\]dist', getline(line('.') + 1))
call assert_notmatch('Migrate', getline(line('.') + 2))
call packview#Row('migrate')
call assert_equal('[Packview]', bufname())
call cursor(1, 1)
call assert_equal(0, filereadable(g:packview_config))
call assert_match('native start', join(getline(1, '$')))
call assert_match('native opt', join(getline(1, '$')))
call search('shared .*native opt')
call packview#Row('details')
normal o
call assert_equal('https://github.com/fixture/shared', g:opened_repo)
call assert_match('Path', getline(line('.') + 1))
call packview#Row('migrate')
call assert_equal([{'repo': 'https://github.com/fixture/shared.git', 'lazy': v:true}], json_decode(join(getline(1,'$'))))
call assert_equal(0, filereadable(g:packview_config))
bwipeout!
call cursor(1, 1)
call search('tree .*vim-plug')
normal o
call assert_equal('https://github.com/fixture/tree', g:opened_repo)
call packview#Row('migrate')
call assert_equal([{'repo': 'https://github.com/fixture/tree.git', 'commands': ['TreeToggle'],
    \\ 'filetypes': ['tree'], 'lazy': v:true}], json_decode(join(getline(1,'$'))))
write
close
call cursor(1, 1)
call search('sample .*Vundle')
normal m
call assert_equal('https://github.com/fixture/sample.git', json_decode(join(getline(1,'$')))[1].repo)
write
close
call cursor(1, 1)
call search('sample .*Vundle')
try
    call packview#Row('migrate')
    call assert_report('Expected duplicate migration to fail')
catch /already contains/
endtry
call assert_equal('[Packview]', bufname())
call cursor(1, 1)
call search('built .*vim-plug')
try
    call packview#Row('migrate')
    call assert_report('Expected build hook to need manual migration')
catch /do option/
endtry
call assert_equal(0, exists(':TreeToggle'))
unlet g:plugs g:vundle#bundles
PackviewReload
call assert_equal(2, exists(':TreeToggle'))
call cursor(1, 1)
call search('sample')
normal o
call assert_equal('https://github.com/fixture/sample', g:opened_repo)
call assert_equal(5, len(packview#Status()))""")
    sample = work / "sample"
    sample.mkdir()
    git(sample, "init", "-qb", "main")
    version(sample, "let g:sample_runs = get(g:, 'sample_runs', 0) + 1")
    for repo, name in [(optional, "tree"), (sample, "sample")]:
        git(repo, "bundle", "create", str(work / f"{name}.bundle"), "--all")
    run(work, """let $GIT_CONFIG_COUNT = '2'
let $GIT_CONFIG_KEY_0 = 'url.' . $PV_WORK . '/tree.bundle.insteadOf'
let $GIT_CONFIG_VALUE_0 = 'https://github.com/fixture/tree.git'
let $GIT_CONFIG_KEY_1 = 'url.' . $PV_WORK . '/sample.bundle.insteadOf'
let $GIT_CONFIG_VALUE_1 = 'https://github.com/fixture/sample.git'
PackviewInstall!
call assert_equal('waiting', packview#Status()[0].state)
call assert_equal('loaded', packview#Status()[1].state)
call assert_equal(1, g:sample_runs)
TreeToggle
call assert_equal('command TreeToggle', packview#Status()[0].reason)
call assert_equal(1, g:tree_toggled)
call assert_equal([], filter(packview#Status(), 'v:val.name =~# "^pv_"'))""")
    print("Passed native discovery, reviewed migrations from vim-plug and Vundle, and installation.")


def cleanup(work):
    work.mkdir()
    repo = work / "source"
    repo.mkdir()
    git(repo, "init", "-qb", "main")
    version(repo, '" fixture')
    entries = [dict(name=name, repo=repo.as_posix(), lazy=True)
               for name in ("nginx.vim", "iptables", "third", "keep")]
    rc = work / "vimrc"
    rc.write_text("let g:packview_plugins = " + json.dumps(entries).replace("true", "v:true"))
    run(work, "PackviewInstall!", vimrc=rc)
    version(repo, '" second revision')
    run(work, "PackviewUpdate! nginx.vim", vimrc=rc)
    run(work, r"""Packview
call search('^  Waiting ')
normal A
call search('\[x\] keep')
call feedkeys("\<Space>", 'xt')
normal d
call assert_equal(['disabled', 'disabled', 'disabled', 'waiting'], map(packview#Status()[:3], 'v:val.state'))
call search('^  Disabled ')
normal A
normal A
call assert_equal(0, search('\[x\]', 'nw'))
normal A
call search('\[x\] third')
call feedkeys("\<Space>", 'xt')
let versions = g:packview_root . '/versions/'
call feedkeys("xn\<CR>", 'xt')
call assert_true(isdirectory(versions . 'nginx.vim'))
call assert_true(search('\[x\] iptables', 'nw') > 0)
call feedkeys("xy\<CR>", 'xt')
call assert_false(isdirectory(versions . 'nginx.vim'))
call assert_false(isdirectory(versions . 'iptables'))
call assert_true(isdirectory(versions . 'third'))
call assert_true(isdirectory(versions . 'keep'))
call search('^  Disabled ')
normal A
normal d
call assert_equal(['missing', 'missing', 'waiting', 'waiting'], map(packview#Status()[:3], 'v:val.state'))
PackviewInstall!
call writefile(['done'], $PV_WORK . '/bulk-verified')""", vimrc=rc)
    assert (work / "bulk-verified").is_file()
    rc.write_text("let g:packview_plugins = " + json.dumps(entries[3:]).replace("true", "v:true"))
    run(work, r"""Packview
let leftovers = filter(packview#Status(), 'v:val.state ==# "orphan"')
call assert_equal(['iptables', 'nginx.vim', 'third'], map(copy(leftovers), 'v:val.name'))
call assert_equal(1, search('Discovered .*x to uninstall') > 0)
call assert_equal(1, search('nginx.vim .*no longer declared') > 0)
call feedkeys("n\<CR>", 't')
call packview#Row('clean')
call assert_true(isdirectory(leftovers[1].path))
call feedkeys("yes\<CR>", 't')
call packview#Row('clean')
call assert_false(isdirectory(leftovers[1].path))
call assert_true(isdirectory(leftovers[0].path))
call assert_equal(['iptables', 'third'], map(filter(packview#Status(), 'v:val.state ==# "orphan"'), 'v:val.name'))
call assert_equal(0, search('nginx.vim .*no longer declared', 'nw'))
call assert_true(search('Clean (C)') > 0)
call feedkeys("\<CR>", 't')
call packview#Activate()
call assert_true(isdirectory(leftovers[0].path))
call assert_true(isdirectory(leftovers[2].path))
call feedkeys("Cy\<CR>", 'xt')
call assert_false(isdirectory(leftovers[0].path))
call assert_false(isdirectory(leftovers[2].path))
call assert_equal('waiting', packview#Status()[0].state)
normal C
call assert_match('No undeclared Packview installs', join(getline(1, '$')))
call writefile(['done'], $PV_WORK . '/verified')""", vimrc=rc)
    assert (work / "verified").is_file()
    assert (repo / ".git").is_dir()
    print("Passed discovery and confirmed cleanup of undeclared Packview installations.")


def vimrc_adoption(work):
    work.mkdir()
    vimdir = work / ("vimfiles" if os.name == "nt" else ".vim")
    lock = vimdir / "packview.lock"
    vimrc = work / "vimrc"
    vimrc.write_text("set nocompatible\n", encoding="utf-8")
    shas = {}
    branch_tips = {}
    for name, kind in [("tree", "start"), ("helper", "opt")]:
        repo = work / "native" / "pack" / "local" / kind / name
        repo.mkdir(parents=True)
        git(repo, "init", "-qb", "main")
        shas[name] = version(repo, f"let g:{name}_version = 1")
        git(repo, "remote", "add", "origin", f"https://example.org/{name}.git")
        branch_tips[name] = version(repo, f"let g:{name}_version = 2")
        git(repo, "bundle", "create", str(work / f"{name}.bundle"), "--all")
        git(repo, "checkout", "-q", "--detach", shas[name])
    run(work, """let &packpath = $PV_WORK . '/native'
Packview
call search('tree .*native start')
call packview#Row('mark')
call search('helper .*native opt')
call packview#Row('mark')
normal m
call assert_match('Review plugin adoption', getline(1))
normal q
call assert_false(filereadable(expand(has('win32') ? '~/vimfiles/packview.lock' : '~/.vim/packview.lock')))
normal m
normal a
call assert_equal(fnamemodify($PV_VIMRC, ':p'), expand('%:p'))
call assert_equal(1, &modified)
write""", vimrc=vimrc)
    captured = json.loads(lock.read_text())
    assert {k: v['commit'] for k, v in captured.items()} == shas
    assert not any(sha in vimrc.read_text() for sha in shas.values())

    vim9rc = work / "vim9rc"
    vim9rc.write_text("vim9script\ng:packview_config = '/missing/legacy.json'\n"
                      "g:packview_plugins = [{repo: 'fixture/already-declared'}]\n")
    run(work, """let &packpath = $PV_WORK . '/native'
Packview
call search('helper .*native opt')
normal m
normal a
write
execute 'source ' .. fnameescape($PV_VIMRC)
PackviewReload
call assert_equal(2, len(g:packview_plugins))
call assert_equal('fixture/already-declared', g:packview_plugins[0].repo)
call assert_equal(v:true, g:packview_plugins[1].lazy)
let g:packview_plugins = 'invalid'
try
    PackviewReload
    call assert_report('Expected invalid vimrc list to fail')
catch /Expected g:packview_plugins/
endtry
call assert_equal('already-declared', packview#Status()[0].name)""", vimrc=vim9rc)

    other = work / "other machine"
    other.mkdir()
    shutil.copy(vimrc, other / "vimrc")
    other_lock = other / vimdir.name / lock.name
    assert not other_lock.exists()
    # Both machines can reach the same fixture remotes independently.
    remotes = """let $GIT_CONFIG_COUNT = '2'
let $GIT_CONFIG_KEY_0 = 'url.' . $PV_WORK . '/../tree.bundle.insteadOf'
let $GIT_CONFIG_VALUE_0 = 'https://example.org/tree.git'
let $GIT_CONFIG_KEY_1 = 'url.' . $PV_WORK . '/../helper.bundle.insteadOf'
let $GIT_CONFIG_VALUE_1 = 'https://example.org/helper.git'
"""
    run(other, remotes + """PackviewInstall
let start = reltime()
while !exists('g:tree_version') && reltimefloat(reltime(start)) < 20
    sleep 20m
endwhile
if !exists('g:tree_version')
    Packview
    throw join(getline(1, '$')) .. execute('messages')
endif
call assert_equal(2, g:tree_version)
call assert_false(exists('g:helper_version'))
PackviewLoad helper
call assert_equal(2, g:helper_version)""", vimrc=other / "vimrc")
    installed = json.loads(other_lock.read_text())
    assert {name: entry["commit"] for name, entry in installed.items()} == branch_tips

    tree = work / "native" / "pack" / "local" / "start" / "tree"
    git(tree, "checkout", "-q", "main")
    latest = version(tree, "let g:tree_version = 3")
    git(tree, "bundle", "create", str(work / "tree.bundle"), "--all")
    run(other, remotes + """PackviewInstall!
call assert_equal(2, g:tree_version)
let tree = filter(packview#Status(), 'v:val.name ==# "tree"')[0]
call assert_equal(tree.loaded, tree.locked)
PackviewUpdate! tree
call assert_equal('restart required', filter(packview#Status(), 'v:val.name ==# "tree"')[0].state)
let g:packview_plugins = []
PackviewReload
call assert_equal('restart required', packview#Status()[0].state)""", vimrc=other / "vimrc")
    updated = json.loads(other_lock.read_text())
    assert updated["tree"]["commit"] == latest
    assert updated["helper"] == installed["helper"]
    assert json.loads(lock.read_text()) == captured
    assert (other / "vimrc").read_bytes() == vimrc.read_bytes()
    print("Passed vimrc-only setup on a second machine, local revision reuse, and independent updates.")


def dashboard_groups(work):
    work.mkdir()
    repo = work / "plugins"
    repo.mkdir()
    git(repo, "init", "-qb", "main")
    version(repo, '" dashboard fixture')
    entries = [dict(name="first", repo=repo.as_posix()),
               dict(name="second", repo=repo.as_posix(), lazy=True)]
    (work / "manifest.json").write_text(json.dumps(entries))
    run(work, r"""PackviewInstall!
Packview
normal j
call assert_match('^  Loaded  (1)  ▾', getline('.'))
normal j
call feedkeys("\<Space>\<CR>", 'xt')
call assert_match('Source', getline(line('.') + 1))
normal k
call feedkeys("\<CR>", 'xt')
call assert_match('^  Loaded  (1)  ▸', getline('.'))
call assert_equal(0, search('first .*ms\|Source', 'nw'))
normal j
call assert_match('^  Waiting  (1)', getline('.'))
call packview#Activate(v:false)
call assert_match('Waiting  (1)  ▸', getline('.'))
call assert_equal(0, search('second .*manual', 'nw'))
normal k
call assert_match('Loaded  (1)  ▸', getline('.'))
let oldline = line('.')
let entries = json_decode(join(readfile(g:packview_config)))
call add(entries, {'name': 'later', 'repo': entries[0].repo})
call writefile([json_encode(entries)], g:packview_config)
PackviewReload
call packview#Redraw()
call assert_true(line('.') > oldline)
call assert_match('Loaded  (1)  ▸', getline('.'))
call packview#Activate(v:false)
call assert_match('\[x\] first', getline(line('.') + 1))
call assert_match('Source', getline(line('.') + 2))
call assert_equal(0, search('second .*manual', 'nw'))
normal P
normal j
call feedkeys("\<CR>", 'xt')
call assert_match('slowest first .*▸', getline('.'))
call assert_equal(0, search('first .*ms', 'nw'))
normal 1
call search('^  Waiting ')
call assert_match('Waiting  (1)  ▸', getline('.'))
call feedkeys("\<CR>", 'xt')
call assert_match('second .*manual', getline(line('.') + 1))
call search('^  Loaded ')
call feedkeys("\<CR>", 'xt')
normal q
Packview
call assert_true(search('^  Loaded  (1)  ▾', 'nw') > 0)""")
    print("Passed dashboard group toggles, navigation, marks, details and profile.")


def colorscheme_dashboard(work):
    work.mkdir()
    entries = []
    for name in ("dusk", "colors-helper", "dawn"):
        repo = work / name
        repo.mkdir()
        git(repo, "init", "-qb", "main")
        colors = repo / "colors"
        colors.mkdir()
        if name == "colors-helper":
            (colors / "README").write_text("No themes here")
        else:
            for variant in (name, name + "-soft"):
                (colors / (variant + ".vim")).write_text(f"let g:colors_name = '{variant}'\n")
        version(repo, '" plugin')
        entries.append(dict(name=name, repo=repo.as_posix(), lazy=name == "dawn"))
    (work / "manifest.json").write_text(json.dumps(entries))
    run(work, r"""PackviewInstall!
colorscheme dusk-soft
Packview
let header = search('^  Colorschemes  (2)', 'nw')
call assert_true(header > 0)
call assert_match('dusk .*loaded .*current .*dusk-soft', getline(header + 1))
call assert_match('dawn .*waiting .*manual/dependency', getline(header + 2))
call assert_true(search('^  Loaded  (1)', 'nw') > 0)
call assert_equal(0, search('^  Waiting ', 'nw'))
call assert_equal(['loaded', 'loaded', 'waiting'], map(packview#Status()[:2], 'v:val.state'))
call cursor(header + 1, 1)
normal A
call assert_equal(2, len(filter(getline(1, '$'), 'v:val =~# "\\[x\\]"')))
call assert_equal(0, search('\[x\] colors-helper', 'nw'))
normal A
call packview#Activate()
call assert_true(search('Schemes .*dusk, dusk-soft', 'nw') > 0)
call packview#Page('Profile')
call assert_true(search('dusk .*colorscheme', 'nw') > 0)
call assert_equal(0, search('^  Colorschemes ', 'nw'))
call packview#Page('Plugins')
colorscheme default
call assert_equal(0, search('current .*dusk-soft', 'nw'))
call search('^  Colorschemes ')
call search('dawn .*waiting')
normal d
call assert_true(search('^  Colorschemes  (1)', 'nw') > 0)
call assert_true(search('dawn .*colorscheme', 'nw') > 0)
call assert_equal('disabled', packview#Status()[2].state)""")
    print("Passed colorscheme grouping, current variant, details, marks and profile.")


def colorschemes(work):
    if os.name == "nt":
        return
    repo = work / "theme source"
    colors = repo / "colors"
    colors.mkdir(parents=True)
    git(repo, "init", "-qb", "main")
    theme = colors / "fixture.vim"
    theme.write_text("let g:colors_name = 'first'\n")
    plugin = "let g:theme_loads = get(g:, 'theme_loads', 0) + 1"
    first = version(repo, plugin)
    entry = dict(repo=repo.as_posix(), name="theme.vim")
    manifest = work / "manifest.json"
    manifest.write_text(json.dumps([entry]))
    lock = work / "manifest.json.lock"
    opt = work / ".vim/pack/packview/opt"
    link = opt / "pv-color-theme.vim"
    vimrc = work / "vimrc"
    vimrc.write_text("""set nocompatible
let g:packview_config = $PV_WORK . "/manifest.json"
colorscheme fixture
call assert_false(exists('g:theme_loads'))
""")
    run(work, """PackviewInstall
let start = reltime()
while !exists('g:theme_loads') && reltimefloat(reltime(start)) < 20
    sleep 20m
endwhile
call assert_equal(1, g:theme_loads)""")
    pinned = lock.read_bytes()
    assert link.is_symlink() and first in link.resolve().parts
    run(work, """call assert_equal('first', g:colors_name)
call assert_equal(1, g:theme_loads)
Packview
call assert_notmatch('pv-color-', join(getline(1, '$')))""", vimrc=vimrc)

    # Backfill existing installations without changing the lock or loading lazy plugins.
    link.unlink()
    link.symlink_to(repo)
    run(work, """try
    PackviewInstall!
    call assert_report('Expected a link conflict')
catch /Colorscheme path already in use/
endtry""")
    assert link.resolve() == repo
    link.unlink()
    manifest.write_text(json.dumps([dict(entry, lazy=True)]))
    run(work, "PackviewInstall!")
    assert lock.read_bytes() == pinned
    run(work, """call assert_equal('first', g:colors_name)
call assert_false(exists('g:theme_loads'))""", vimrc=vimrc)

    theme.write_text("let g:colors_name = 'second'\n")
    second = version(repo, plugin)
    run(work, "PackviewUpdate! theme.vim")
    assert second in link.resolve().parts
    run(work, "call assert_equal('second', g:colors_name)", vimrc=vimrc)
    theme.unlink()
    version(repo, plugin)
    run(work, "PackviewUpdate! theme.vim")
    assert not link.is_symlink()
    lock.write_bytes(pinned)
    run(work, "PackviewRestore!")
    assert first in link.resolve().parts
    run(work, """Packview
call search('theme.vim')
call packview#Row('toggle')
call assert_equal('', getftype(expand('~/.vim/pack/packview/opt/pv-color-theme.vim')))
call search('^  Disabled  (')
call search('theme.vim')
call packview#Row('toggle')""")
    assert link.is_symlink()

    foreign = opt / "pv-color-unrelated"
    foreign.symlink_to(repo)
    manifest.write_text("[]")
    run(work, r"""Packview
call feedkeys("Cy\<CR>", 'xt')""")
    assert not link.is_symlink() and foreign.resolve() == repo
    assert not (work / "installed packages/versions/theme.vim").exists()
    print("Passed vimrc colorscheme lookup, backfill, lazy loading, update, restore and removal.")


def missing_only(work):
    work.mkdir()
    existing = work / "existing"
    incoming = work / "incoming"
    for repo in (existing, incoming):
        repo.mkdir()
        git(repo, "init", "-qb", "main")
        version(repo, '" initial revision')
    manifest = work / "manifest.json"
    lock = work / "manifest.json.lock"
    specs = [dict(name="loaded", repo=existing.as_posix()),
             dict(name="waiting", repo=existing.as_posix(), lazy=True),
             dict(name="removed", repo=incoming.as_posix())]
    manifest.write_text(json.dumps(specs))
    run(work, "PackviewInstall!")
    before = json.loads(lock.read_text())
    versions = work / "installed packages" / "versions"
    (versions / "removed").rename(work / "aside")
    version(incoming, '" newer revision')
    version(existing, '" update available')
    specs.extend(dict(name=name, repo=incoming.as_posix()) for name in ("first", "second"))
    manifest.write_text(json.dumps(specs))

    # Capture only Git operations after the dashboard's initial update check.
    run(work, r"""Packview
let start = reltime()
while search('checking for updates', 'nw') && reltimefloat(reltime(start)) < 15
    sleep 20m
endwhile
call assert_true(search('waiting .*updates available', 'nw') > 0)
let $GIT_TRACE2_EVENT = $PV_WORK . '/install.trace'
normal I
let start = reltime()
while (!search('Sync complete\|Sync error', 'nw') || search('checking for updates', 'nw')) && reltimefloat(reltime(start)) < 20
    sleep 20m
endwhile
call assert_match('Sync complete · Installed 3 plugins', join(getline(1, '$')))
call assert_true(search('waiting .*updates available', 'nw') > 0)
call assert_true(search('removed .*updates available', 'nw') > 0)
call assert_equal(['loaded', 'waiting', 'loaded', 'loaded', 'loaded'], map(packview#Status()[:4], 'v:val.state'))""")
    after = json.loads(lock.read_text())
    assert all(after[name] == entry for name, entry in before.items())
    events = map(json.loads, (work / "install.trace").read_text().splitlines())
    commands = [event["argv"] for event in events if event["event"] == "start"]
    assert sum("clone" in args for args in commands) == 3
    for args in commands:
        assert not any(path in " ".join(args) for path in ("pv_loaded", "pv_waiting", existing.as_posix())), args

    # An already-installed plugin with local edits must not block a repeat install.
    script = next((versions / "waiting").rglob("fixture.vim"))
    script.write_text('" local edit')
    stamp = lock.stat().st_mtime_ns
    run(work, """PackviewInstall!
call assert_match('No missing plugins', execute('messages'))""")
    assert script.read_text() == '" local edit'
    assert lock.stat().st_mtime_ns == stamp
    print("Passed missing-only dashboard install and repeat foreground install.")


def main(work):
    base = work / "base"
    tool = work / "example tool"
    for repo in (base, tool):
        repo.mkdir()
        git(repo, "init", "-qb", "main")
    (base / "ftplugin").mkdir()
    (base / "ftplugin" / "sample.vim").write_text("let b:sample_loaded = 1\n")
    git(base, "add", "ftplugin")
    version(base, "let g:base_runs = get(g:, 'base_runs', 0) + 1")
    impl = """if !exists('g:base_runs') | throw 'missing dependency' | endif
command! -nargs=* -bang -range Example let g:seen = [<q-args>, <bang>0, <line1>, <line2>]"""
    old = version(tool, impl)
    manifest = work / "manifest.json"
    lock = work / "manifest.json.lock"
    specs = [dict(name="base", repo=base.as_posix(), filetypes=["sample"]),
             dict(name="tool", repo=tool.as_posix(), commands=["Example"], depends=["base"])]
    manifest.write_text(json.dumps(specs))
    run(work, r"""call assert_equal('missing', packview#Status()[0].state)
PackviewInstall!
call assert_equal('waiting', packview#Status()[1].state)
call setline(1, ['one','two','three'])
silent 2,3Example! alpha beta
call assert_equal(['alpha beta', 1, 2, 3], g:seen)
call assert_equal(1, g:base_runs)
call assert_equal('dependency of tool', packview#Status()[0].reason)
PackviewReload
call assert_equal(1, g:base_runs)
Packview
call assert_true(search('checking for updates', 'nw') > 0)
let started = reltime()
while search('checking for updates', 'nw') && reltimefloat(reltime(started)) < 15
    sleep 30m
endwhile
call assert_true(search('All plugins up-to-date', 'nw') > 0)
normal U
call assert_match('no confirmed updates', execute('messages'))
call assert_match('loaded', join(getline(1, '$')))
call assert_equal(2, tabpagenr('$'))
call assert_equal('', &l:wincolor)
call assert_true(!empty(prop_list(1)))
call packview#Move(1)
call assert_match('^  Loaded ', getline('.'))
call packview#Move(1)
call assert_match('base', getline('.'))
call feedkeys("\<Space>", 'xt')
let base_row = getline(search('\[x\] base ', 'nw'))
let tool_row = getline(search(' tool .*command Example', 'nw'))
call assert_match('dependency of tool', base_row)
call assert_match('command Example', tool_row)
call assert_equal(match(base_row, 'base '), match(tool_row, 'tool '))
call assert_equal(match(base_row, ' ms '), match(tool_row, ' ms '))
call assert_equal(match(base_row, 'dependency of tool'), match(tool_row, 'command Example'))
call feedkeys("\<Space>", 'xt')
call assert_false(&l:cursorline)
call assert_match('^<LeftMouse>.*Activate(v:false)', maparg('<LeftMouse>', 'n'))
call packview#Activate(v:false)
call assert_notmatch('Source', getline(line('.') + 1))
call feedkeys("\<CR>", 'xt')
call assert_match('Source', getline(line('.') + 1))
call packview#Move(1)
call assert_match('tool', getline('.'))
call assert_match('PackviewInstall', maparg('I', 'n'))
call assert_match('PackviewUpdate', maparg('U', 'n'))
call assert_match("Row('update')", maparg('u', 'n'))
call assert_match('PackviewReload', maparg('E', 'n'))
normal P
call assert_match('slowest first', join(getline(1, '$')))
for [button, shortcut, tone] in [['Install', 'I', 'PackviewKey'], ['Update', 'U', 'PackviewKey'], ['Profile', 'P', 'PackviewActiveKey']]
    let button_line = search(button . ' (' . shortcut . ')', 'nw')
    call assert_true(button_line > 0)
    let key_col = match(getline(button_line), '(' . shortcut . ')') + 1
    call assert_equal(1, len(filter(prop_list(button_line), 'v:val.col == key_col && v:val.length == 3 && v:val.type ==# tone')))
endfor
call packview#Page('Help')
call assert_match('Keyboard', join(getline(1, '$')))
call cursor(1, 1)
call assert_equal(0, search('Plugins (1)', 'nw'))
call assert_equal(1, search('Packview', 'cW'))
call packview#Activate()
call assert_match('Loaded  (2)', join(getline(1, '$')))
call packview#Close()
call assert_equal(1, tabpagenr('$'))
let paths = [&runtimepath, &packpath]
PackviewReload base
call assert_equal(2, g:base_runs)
call assert_equal(paths, [&runtimepath, &packpath])
let entries = json_decode(join(readfile(g:packview_config)))
let entries[1].enabled = v:false
call writefile([json_encode(entries)], g:packview_config)
PackviewReload
call assert_equal('restart required', packview#Status()[1].state)""")
    assert json.loads(lock.read_text())["tool"]["commit"] == old
    run(work, """PackviewReload
call assert_equal(0, exists(':Example'))
filetype plugin on
setfiletype sample
call assert_equal(1, b:sample_loaded)
call assert_equal('filetype sample', packview#Status()[0].reason)
call assert_equal('disabled', packview#Status()[1].state)""")
    manifest.write_text(json.dumps(specs))
    run(work, """Packview
call search(' base   ', 'w')
try
    normal d
    throw 'expected dependency check'
catch /tool depends on disabled plugin base/
endtry
normal A
normal d
call assert_equal(['disabled', 'disabled'], map(packview#Status()[:1], 'v:val.state'))
normal A
normal d
call assert_equal(['waiting', 'waiting'], map(packview#Status()[:1], 'v:val.state'))
call search(' tool   ', 'w')
normal d
call assert_equal(0, exists(':Example'))
PackviewReload
call assert_equal('disabled', packview#Status()[1].state)""")
    run(work, """call assert_equal(0, exists(':Example'))
Packview
call search(' tool$', 'w')
normal d
call assert_equal(2, exists(':Example'))
Example
normal d
call assert_equal('restart required', packview#Status()[1].state)""")
    run(work, """call assert_equal('disabled', packview#Status()[1].state)
Packview
call search(' tool$', 'w')
normal d
call assert_equal('waiting', packview#Status()[1].state)""")
    # Neither worker can finish until both are running. Fail one batch to
    # verify that the other batch's success cannot produce an all-clear.
    probe = work / "parallel probe"
    for folder in ("plugin", "autoload"):
        shutil.copytree(PROJECT / folder, probe / folder)
    worker = probe / "autoload" / "packview_worker.vim"
    worker.rename(worker.with_name("original.vim"))
    worker.write_text("""let batch = json_decode(join(readfile($PACKVIEW_CHECK)))
call writefile(keys(batch), $PV_WORK . '/started-' . getpid())
let started = reltime()
while len(glob($PV_WORK . '/started-*', 0, 1)) < 2
    if reltimefloat(reltime(started)) > 10 | cquit 1 | endif
    sleep 20m
endwhile
if has_key(batch, 'tool') | cquit 1 | endif
execute 'source ' . fnameescape($PACKVIEW_MANAGER . '/autoload/original.vim')
""")
    run(work, """Packview
let started = reltime()
while search('checking for updates', 'nw') && reltimefloat(reltime(started)) < 15
    sleep 30m
endwhile
call assert_true(search('tool .*update check failed', 'nw') > 0)
PackviewUpdate!
call assert_match('no confirmed updates', execute('messages'))
call assert_equal(0, search('base .*update check failed', 'nw'))
call assert_equal(0, search('All plugins up-to-date', 'nw'))
""", project=probe)
    assert len(list(work.glob("started-*"))) == 2
    git(tool, "commit", "--allow-empty", "-qm", "longer commit subject")
    new = version(tool, impl + "\nlet g:new_version = 1")
    before = lock.read_bytes()
    # A dirty, up-to-date checkout would abort the sync if U included it.
    base_script = next((work / "installed packages").rglob("pv_base/plugin/fixture.vim"))
    original = base_script.read_bytes()
    try:
        base_script.write_bytes(original + b'\n" local edit\n')
        run(work, r"""Packview
let started = reltime()
while search('checking for updates', 'nw') && reltimefloat(reltime(started)) < 15
    sleep 30m
endwhile
call assert_true(search('tool .*updates available', 'nw') > 0)
normal U
let started = reltime()
while !search('Sync complete\|Sync error', 'nw') && reltimefloat(reltime(started)) < 15
    sleep 30m
endwhile
call assert_match('Sync complete', join(getline(1, '$')))""")
        updated = json.loads(lock.read_bytes())
        assert updated["tool"]["commit"] == new
        assert updated["base"] == json.loads(before)["base"]
    finally:
        base_script.write_bytes(original)
        lock.write_bytes(before)
    run(work, f"""Packview
let started = reltime()
while search('checking for updates', 'nw') && reltimefloat(reltime(started)) < 15
    sleep 30m
endwhile
call assert_true(search('tool .*updates available', 'nw') > 0)
call assert_equal(0, search('All plugins up-to-date', 'nw'))
call assert_equal(1, len(filter(getline(1, '$'), {{_, l -> l =~ 'updates available'}})))
let badge = search('tool .*updates available', 'nw')
let active = filter(prop_list(badge), 'v:val.type ==# "PackviewActive"')[0]
call assert_equal('updates available', strpart(getline(badge), active.col - 1, active.length))
call assert_true(search('{new[:7]}.*fixture  *(.*ago)', 'w') > 0)
let first = getline('.')
let second = getline(line('.') + 1)
call assert_match('longer commit subject   (.*ago)', second)
call assert_equal(strdisplaywidth(matchstr(first, '^[^(]*')), strdisplaywidth(matchstr(second, '^[^(]*')))
normal u
let started = reltime()
while !search('Sync complete', 'nw') && reltimefloat(reltime(started)) < 15
    sleep 30m
endwhile
call assert_equal(0, search('updates available', 'nw'))
call assert_match('Sync complete', join(getline(1, '$')))
""")
    assert json.loads(lock.read_bytes())["tool"]["commit"] == new
    lock.write_bytes(before)
    run(work, """PackviewRestore!
Example
call assert_false(exists('g:new_version'))
PackviewUpdate! tool
call assert_equal('restart required', packview#Status()[1].state)
call assert_notequal(packview#Status()[1].loaded, packview#Status()[1].locked)""")
    assert json.loads(lock.read_text())["tool"]["commit"] == new
    run(work, """PackviewInstall!
Example
call assert_equal(1, g:new_version)""")
    # Restore into an empty installation without consulting the latest branch tip.
    pinned = json.loads(lock.read_text())
    pinned["tool"]["commit"] = old
    lock.write_text(json.dumps(pinned))
    run(work, """PackviewRestore!
Example
call assert_false(exists('g:new_version'))""", root='fresh root')
    before = lock.read_bytes()
    specs.append(dict(name="broken", repo=(work / "absent").as_posix()))
    manifest.write_text(json.dumps(specs))
    run(work, """let failed = 0
try
    PackviewUpdate!
catch
    let failed = 1
endtry
call assert_equal(1, failed)""")
    assert lock.read_bytes() == before
    assert not Path(str(lock) + ".busy").exists()
    specs.pop()
    manifest.write_text(json.dumps(specs))
    run(work, """let original = readfile(g:packview_config)
call writefile(['[{"repo": "x/y", "depends": ["y"]}]'], g:packview_config)
let failed = 0
try
    PackviewReload
catch /Dependency cycle/
    let failed = 1
endtry
call assert_equal(1, failed)
call assert_equal('waiting', packview#Status()[1].state)
call writefile(original, g:packview_config)
let entries = json_decode(join(original))
let entries[1].enabled = v:false
call writefile([json_encode(entries)], g:packview_config)
PackviewReload
call assert_equal(0, exists(':Example'))
call writefile(original, g:packview_config)
PackviewReload
call assert_equal(2, exists(':Example'))
call mkdir(g:packview_config . '.lock.busy')
let failed = 0
try
    PackviewInstall!
catch /Another sync/
    let failed = 1
endtry
call assert_equal(1, failed)
call delete(g:packview_config . '.lock.busy', 'd')
""")
    # Exercise the HTTPS spec/resolution path offline via Git's URL rewriting.
    git(base, "config", "uploadpack.allowFilter", "true")
    manifest.write_text(json.dumps([dict(repo="fixture/base", branch="main")]))
    lock.unlink()
    os.environ.update(GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0=f"url.{base.as_uri()}.insteadOf",
                      GIT_CONFIG_VALUE_0="https://github.com/fixture/base")
    run(work, """PackviewInstall!
call assert_equal(1, g:base_runs)
call assert_equal('loaded', packview#Status()[0].state)
Packview
normal! 7G
call packview#Row('details')
close""", root="remote fixture")
    checkout = next((work / "remote fixture").rglob("pv_base"))
    assert git(checkout, "config", "--get", "remote.origin.partialclonefilter") == "blob:none"
    assert json.loads(lock.read_text())["base"]["repo"] == "https://github.com/fixture/base"
    installed = git(checkout, "rev-parse", "HEAD")
    before = lock.read_bytes()
    incoming = version(base, "let g:base_runs = 2")
    run(work, f"""Packview
let started = reltime()
while search('checking for updates', 'nw') && reltimefloat(reltime(started)) < 15
    sleep 30m
endwhile
call assert_true(search('base .*updates available', 'nw') > 0)
call assert_true(search('{incoming[:7]}.*fixture', 'nw') > 0)
""", root="remote fixture")
    assert git(checkout, "rev-parse", "HEAD") == installed
    assert lock.read_bytes() == before
    run(work, """PackviewInstall
let start = reltime()
while !exists('g:base_runs') && reltimefloat(reltime(start)) < 30
    sleep 25m
endwhile
call assert_equal(1, get(g:, 'base_runs', 0))
call assert_equal('loaded', packview#Status()[0].state)""", root="background fixture")
    # Exercise normal plugin discovery and startup on a real file.
    vimrc = work / "trial.vim"
    vimrc.write_text("set nocompatible nomore\n"
                     "execute 'set runtimepath^=' . fnameescape($PV_PROJECT)\n"
                     "let g:packview_config = $PV_WORK . '/manifest.json'\n"
                     "let g:packview_root = $PV_WORK . '/remote fixture'\n"
                     "filetype plugin indent on\n", encoding="utf-8")
    result = work / "startup.txt"
    subprocess.run([VIM, "-N", "-u", str(vimrc), "-U", "NONE", "-i", "NONE",
                    "-n", "-es", str(work / "example.txt"),
                    "-c", "call writefile([string(g:base_runs), packview#Status()[0].state], $PV_RESULT)",
                    "-c", "qa!"], env=dict(os.environ, PV_PROJECT=PROJECT.as_posix(),
                    PV_WORK=work.as_posix(), PV_RESULT=result.as_posix()), check=True, timeout=20)
    assert result.read_text().splitlines() == ["1", "loaded"]
    target = next((work / "remote fixture").rglob("fixture.vim"))
    target.write_text("let g:locally_edited = 1\n")
    run(work, """let failed = 0
try
    PackviewRestore!
catch /local changes/
    let failed = 1
endtry
call assert_equal(1, failed)""", root="remote fixture")
    print("Passed installation, dependency order, lazy commands and filetypes, dashboard, "
          "disable/reload, update, pinned fresh restore and failed transaction.")


def dev_mode(work):
    work.mkdir()
    source = work / "source" / "tool"
    source.mkdir(parents=True)
    git(source, "init", "-qb", "main")
    sha = version(source, "let g:loaded_from = 'installed'")
    checkout = work / "checkouts" / "tool"
    checkout.mkdir(parents=True)
    git(checkout, "init", "-qb", "main")
    version(checkout, "let g:loaded_from = 'committed'")
    # Uncommitted edits and after/plugin must both load from the folder.
    (checkout / "plugin" / "fixture.vim").write_text("let g:loaded_from = 'working'\n")
    (checkout / "after" / "plugin").mkdir(parents=True)
    (checkout / "after" / "plugin" / "late.vim").write_text("let g:after_runs = get(g:, 'after_runs', 0) + 1\n")
    manifest = work / "manifest.json"
    lock = work / "manifest.json.lock"
    entry = dict(repo=source.as_posix())
    manifest.write_text(json.dumps([entry]))
    run(work, "PackviewInstall!\ncall assert_equal('installed', g:loaded_from)")
    locked = lock.read_bytes()
    manifest.write_text(json.dumps([dict(entry, dev=True)]))
    version(source, "let g:loaded_from = 'newer'")
    before = git(checkout, "status", "--porcelain")
    dev_path = """function! WaitForDev(pattern)
    let started = reltime()
    while !search(a:pattern, 'nw')
        if reltimefloat(reltime(started)) > 10
            throw 'Missing Git status: ' . join(getline(1, '$'))
        endif
        sleep 5m
    endwhile
endfunction
""" + "let g:packview_dev_path = $PV_WORK . '/checkouts'\nPackviewReload\n"
    run(work, dev_path + """call assert_equal('working', g:loaded_from)
doautocmd VimEnter
call assert_equal(1, g:after_runs)
call assert_equal('loaded', packview#Status()[0].state)
call assert_equal('dev', packview#Status()[0].loaded)
PackviewUpdate!
call assert_match('skipped dev: tool', execute('messages'))
PackviewRestore!
PackviewInstall!
Packview
call WaitForDev('tool .*modified$')
call assert_true(search('tool .* ms   startup/config   dev   main   modified$', 'w') > 0)
call assert_equal(0, search('checkouts.tool', 'nw'))
call packview#Activate()
call assert_match('Source .*tool', getline(line('.') + 1))
call assert_match('Folder .*checkouts.tool', getline(line('.') + 3))
call assert_match('Locked .* (inactive)', getline(line('.') + 5))
call packview#Activate()
call packview#Page('Profile')
call assert_true(search('tool .* ms   startup/config   dev   main   modified$', 'nw') > 0)
call assert_equal(0, search('checkouts.tool', 'nw'))
close
let entries = json_decode(join(readfile(g:packview_config)))
unlet entries[0].dev
call writefile([json_encode(entries)], g:packview_config)
PackviewReload
call assert_equal('restart required', packview#Status()[0].state)""")
    assert lock.read_bytes() == locked and json.loads(locked)["tool"]["commit"] == sha
    assert git(checkout, "status", "--porcelain") == before
    (checkout / "autoload").mkdir()
    module = checkout / "autoload" / "fixture.vim"
    module.write_text("function! fixture#value()\nreturn 1\nendfunction\n")
    (checkout / "autoload" / "unused.vim").write_text("throw 'unused'\n")
    manifest.write_text(json.dumps([dict(entry, dev=True, lazy=True)]))
    run(work, dev_path + """call assert_equal(['tool'], getcompletion('PackviewReload to', 'cmdline'))
PackviewReload tool
doautocmd VimEnter
call assert_equal('working', g:loaded_from)
call assert_equal(1, fixture#value())
let paths = [&runtimepath, &packpath]
let dir = g:packview_dev_path . '/tool'
let plugin = dir . '/plugin/fixture.vim'
call writefile(["throw 'broken edit'"], plugin)
try
    PackviewReload tool
    call assert_report('expected reload error')
catch /Reloading tool failed: broken edit/
    call assert_equal('reload error', packview#Status()[0].state)
endtry
call writefile(['function! fixture#value()', 'return 2', 'endfunction'], dir . '/autoload/fixture.vim')
call writefile(['let g:loaded_from = fixture#value()'], plugin)
PackviewReload tool
call assert_equal(2, g:loaded_from)
call assert_equal(2, g:after_runs)
call assert_equal(paths, [&runtimepath, &packpath])
call assert_equal('loaded', packview#Status()[0].state)
call assert_equal('reload', packview#Status()[0].reason)
call writefile(["let g:loaded_from = 'working'"], plugin)""")
    # Turning dev off returns to the locked revision.
    manifest.write_text(json.dumps([entry]))
    run(work, "call assert_equal('installed', g:loaded_from)")
    # Through a real startup, after/plugin runs exactly once, whether the plugin
    # loads with the other plugins or later from a filetype trigger.
    vimrc = work / "dev.vim"
    result = work / "dev.txt"
    for extra, args in [({}, []), (dict(filetypes=["vim"]), [str(work / "sample.vim")])]:
        manifest.write_text(json.dumps([dict(entry, dev=True, **extra)]))
        vimrc.write_text("set nocompatible nomore\n"
                         "execute 'set runtimepath^=' . fnameescape($PV_PROJECT)\n"
                         "let g:packview_config = $PV_WORK . '/manifest.json'\n"
                         "let g:packview_root = $PV_WORK . '/installed packages'\n"
                         "let g:packview_dev_path = $PV_WORK . '/checkouts'\n"
                         "filetype plugin on\n", encoding="utf-8")
        result.unlink(missing_ok=True)
        subprocess.run([VIM, "-N", "-u", str(vimrc), "-U", "NONE", "-i", "NONE", "-n", "-es", *args,
                        "-c", "autocmd VimEnter * call writefile([g:loaded_from, string(g:after_runs)], $PV_RESULT) | qa!"],
                       env=dict(os.environ, PV_PROJECT=PROJECT.as_posix(), PV_WORK=work.as_posix(),
                                PV_RESULT=result.as_posix()), check=True, timeout=30)
        assert result.read_text().splitlines() == ["working", "1"]
    # Clean and modified checkouts share status and timing columns.
    other = checkout.parent / "companion"
    other.mkdir()
    git(other, "init", "-qb", "feature/very-long-branch-name")
    version(other, "let g:companion = 1")
    manifest.write_text(json.dumps([dict(entry, dev=True), dict(repo=other.as_posix(), dev=True)]))
    run(work, dev_path + """set columns=120
Packview
PackviewReload
Packview
call WaitForDev('tool .*modified$')
call WaitForDev('companion .*clean$')
let dirty = getline(search('tool .*dev .*modified', 'w'))
let clean = getline(search('companion .*dev .*clean', 'w'))
call assert_match('feature/very-long-b…', clean)
call assert_equal(strdisplaywidth(split(dirty, 'modified')[0]), strdisplaywidth(split(clean, 'clean')[0]))
call assert_equal(match(dirty, ' ms '), match(clean, ' ms '))
call packview#Activate()
call assert_match('Branch .*feature/very-long-branch-name', getline(line('.') + 4))
close""")
    # Mixed rows use the same marker, timing and trigger columns in both views.
    manifest.write_text(json.dumps([entry, dict(repo=other.as_posix(), dev=True)]))
    run(work, dev_path + """set columns=80
Packview
call WaitForDev('companion .*clean$')
for page in ['Plugins', 'Profile']
    call packview#Page(page)
    let regular = getline(search('tool .* ms   startup/config$', 'w'))
    let local = getline(search('companion .* ms   startup/config   dev   clean$', 'w'))
    call assert_match('● .*tool', regular)
    call assert_match('● .*companion', local)
    call assert_equal(match(regular, ' ms '), match(local, ' ms '))
    call assert_equal(match(regular, 'startup/config'), match(local, 'startup/config'))
endfor
close""")
    # Closing or reloading during status collection must not populate a new dashboard
    # with stale results. Detached checkouts still distinguish untracked files.
    git(other, "checkout", "--detach", "-q")
    (other / "untracked.txt").write_text("change")
    manifest.write_text(json.dumps([dict(repo=other.as_posix(), dev=True)]))
    run(work, dev_path + """set columns=120
Packview
sleep 1m
close
let $GIT_TRACE2_EVENT = $PV_WORK . '/git-trace.json'
Packview
call WaitForDev('companion .*dev .*detached .*modified$')
call packview#Page('Profile')
call packview#Page('Plugins')
sleep 50m
let commands = filter(map(readfile($GIT_TRACE2_EVENT), 'json_decode(v:val)'), 'v:val.event ==# "start"')
call assert_equal(1, len(commands))
call assert_true(index(commands[0].argv, '--porcelain=v2') >= 0)
call assert_true(search('companion .*dev .*detached .*modified$', 'nw') > 0)
close""")
    # A missing folder is an error, not a silent fallback to the installed copy.
    manifest.write_text(json.dumps([dict(entry, dev=True)]))
    run(work, """let g:packview_dev_path = $PV_WORK . '/nowhere'
PackviewReload
call assert_false(exists('g:loaded_from'))
call assert_equal('missing', packview#Status()[0].state)
call assert_match('Dev folder missing', packview#Status()[0].reason)
call assert_match('Dev folder missing', execute('messages'))""")
    print("Passed dev mode: working folder load, skipped sync, dashboard, toggle off and missing folder.")


def sparse_install(work):
    repo = work / "small"
    repo.mkdir(parents=True)
    git(repo, "init", "-qb", "main")
    git(repo, "config", "uploadpack.allowFilter", "true")
    for name in ["test/slow.vim", "data/one.dat", "data/keep.dat", "space here", "nested/space here"]:
        path = repo / name
        path.parent.mkdir(exist_ok=True)
        path.write_text(name)
    rules = repo / ".packviewignore"
    rules.write_bytes(b"\xef\xbb\xbf/test/\r\n# comment\r\n\r\n*.dat\r\n!data/keep.dat\r\n/space here\r\n")
    first = version(repo, "let g:small = 1")
    ignored_blob = git(repo, "rev-parse", "HEAD:test/slow.vim")
    rules.write_text("/data/\n")
    second = version(repo, "let g:small = 2")
    manifest = work / "manifest.json"
    manifest.write_text(json.dumps([dict(repo="fixture/small", commit=first)]))
    remote = f"""let $GIT_CONFIG_COUNT = '1'
let $GIT_CONFIG_KEY_0 = 'url.{repo.as_uri()}.insteadOf'
let $GIT_CONFIG_VALUE_0 = 'https://github.com/fixture/small'
"""
    run(work, remote + "PackviewInstall!\ncall assert_equal(1, g:small)")
    checkout = next((work / "installed packages").rglob("pv_small"))
    assert git(checkout, "rev-parse", "HEAD") == first
    assert git(checkout, "status", "--porcelain") == ""
    assert not (checkout / "test").exists()
    assert not (checkout / "space here").exists()
    assert (checkout / "nested/space here").is_file()
    assert not (checkout / "data/one.dat").exists()
    assert (checkout / "data/keep.dat").is_file()
    assert "?" + ignored_blob in git(checkout, "rev-list", "--objects", "--missing=print", first).splitlines()
    run(work, remote + "PackviewRestore!")
    run(work, remote + "PackviewRestore!\ncall assert_equal(1, g:small)", root="fresh")
    assert not (next((work / "fresh").rglob("pv_small")) / "test").exists()
    (checkout / "plugin/fixture.vim").write_text("let g:local = 1\n")
    run(work, remote + """try
    PackviewRestore!
    call assert_report('Expected dirty sparse checkout rejection')
catch /local changes/
endtry""")
    manifest.write_text(json.dumps([dict(repo="fixture/small")]))
    run(work, remote + "PackviewUpdate! small")
    new = next((work / "installed packages/versions/small" / second).rglob("pv_small"))
    assert not (new / "data").exists() and (new / "test/slow.vim").is_file()
    assert (checkout / "data/keep.dat").is_file()

    # Local bundles use the same rules. Empty rules must preserve normal checkouts.
    manifest.write_text(json.dumps([dict(repo=repo.as_posix())]))
    run(work, "PackviewInstall!\ncall assert_equal(2, g:small)", root="local")
    assert not (next((work / "local").rglob("pv_small")) / "data").exists()
    rules.write_text("# no exclusions\n")
    third = version(repo, "let g:small = 3")
    run(work, "PackviewUpdate! small", root="local")
    full = next((work / "local/versions/small" / third).rglob("pv_small"))
    assert (full / "data/one.dat").is_file()
    assert not (full / ".git/info/sparse-checkout").exists()
    # A tree cannot supply a rules file. Refuse the update before publishing it.
    before = (work / "manifest.json.lock").read_bytes()
    rules.unlink()
    rules.mkdir()
    (rules / "unexpected").write_text("invalid")
    invalid = version(repo, "let g:small = 4")
    run(work, """try
    PackviewUpdate! small
    call assert_report('Expected invalid rules file rejection')
catch /packviewignore must be a regular file/
endtry""", root="local")
    assert (work / "manifest.json.lock").read_bytes() == before
    assert not (work / "local/versions/small" / invalid).exists()
    assert not list((work / "local").glob(".stage-*"))
    print("Passed .packviewignore: partial clone, pinned restore, update and local bundle.")


def sparse_submodules(work):
    dep = work / "dependency"
    dep.mkdir(parents=True)
    git(dep, "init", "-qb", "main")
    version(dep, "let g:dependency = 1")
    repo = work / "parent"
    repo.mkdir()
    git(repo, "init", "-qb", "main")
    for name in ["runtime library", "testing"]:
        git(repo, "-c", "protocol.file.allow=always", "submodule", "add", "-q", str(dep), name)
    (repo / ".packviewignore").write_text("/testing\n")
    version(repo, "let g:parent = 1")
    (work / "manifest.json").write_text(json.dumps([dict(repo=repo.as_posix())]))
    run(work, """let $GIT_CONFIG_COUNT = '1'
let $GIT_CONFIG_KEY_0 = 'protocol.file.allow'
let $GIT_CONFIG_VALUE_0 = 'always'
PackviewInstall!
call assert_equal(1, g:parent)""")
    checkout = next((work / "installed packages").rglob("pv_parent"))
    assert (checkout / "runtime library/plugin/fixture.vim").is_file()
    assert not (checkout / "testing").exists()
    assert not (checkout / ".git/modules/testing").exists()
    assert git(checkout, "status", "--porcelain") == ""
    print("Passed .packviewignore submodule selection.")


def sha256_remote(work):
    repo = work / "modern"
    repo.mkdir(parents=True)
    git(repo, "init", "-qb", "main", "--object-format=sha256")
    git(repo, "config", "uploadpack.allowFilter", "true")
    sha = version(repo, "let g:modern = 1")
    manifest = work / "manifest.json"
    entry = dict(repo="fixture/modern")
    manifest.write_text(json.dumps([entry]))
    remote = f"""let $GIT_CONFIG_COUNT = '1'
let $GIT_CONFIG_KEY_0 = 'url.{repo.as_uri()}.insteadOf'
let $GIT_CONFIG_VALUE_0 = 'https://github.com/fixture/modern'
"""
    run(work, remote + """PackviewInstall!
call assert_equal(1, g:modern)
call assert_false(packview#Revision(repeat('a', 41)))
call assert_false(packview#Revision(repeat('z', 64)))""")
    assert json.loads((work / "manifest.json.lock").read_text())["modern"]["commit"] == sha
    manifest.write_text(json.dumps([dict(entry, commit=sha)]))
    run(work, remote + """PackviewRestore!
call assert_equal(1, g:modern)""", root="restored")
    print("Passed SHA-256 remote install, pin and lockfile restore.")


def real_plugins(work, bundle):
    manifest = []
    for name in ("nerdtree", "vim-fugitive"):
        repo = work / name
        shutil.copytree(bundle / name, repo, ignore=shutil.ignore_patterns(".git"))
        git(repo, "init", "-qb", "main")
        git(repo, "add", "--all")
        git(repo, "commit", "-qm", "Installed plugin sources")
        triggers = {"commands": ["NERDTreeToggle"]} if name == "nerdtree" else {}
        manifest.append(dict(name=name, repo=repo.as_posix(), **triggers))
    (work / "manifest.json").write_text(json.dumps(manifest))
    run(work, """PackviewInstall!
call assert_equal('waiting', packview#Status()[0].state)
call assert_equal('loaded', packview#Status()[1].state)
call assert_equal(2, exists(':Git'))
NERDTreeToggle
call assert_equal('nerdtree', &filetype)
call assert_equal('command NERDTreeToggle', packview#Status()[0].reason)
NERDTreeToggle
Packview
call assert_match('NERDTreeToggle', join(getline(1, '$')))
close""", root="real plugins")
    print("Passed NERDTree and Fugitive smoke test.")


if __name__ == "__main__":
    # Cleanup rejects symlinked paths, including macOS's /var alias for /private/var.
    directory = Path(tempfile.gettempdir()).resolve() / ("packview-" + uuid.uuid4().hex)
    directory.mkdir()
    try:
        self_update(directory / "self update")
        vimrc_adoption(directory / "vimrc adoption")
        declaration_names(directory / "names")
        discovery(directory / "discovery")
        cleanup(directory / "cleanup")
        dev_mode(directory / "dev mode")
        sparse_install(directory / "sparse install")
        sparse_submodules(directory / "sparse submodules")
        sha256_remote(directory / "sha256")
        dashboard_groups(directory / "groups")
        colorscheme_dashboard(directory / "theme dashboard")
        colorschemes(directory / "colorschemes")
        missing_only(directory / "missing only")
        main(directory)
        if len(sys.argv) > 2:
            real_plugins(directory, Path(sys.argv[2]))
    finally:
        def writable_retry(fn, path, error):
            os.chmod(path, stat.S_IWRITE)
            fn(path)
        shutil.rmtree(directory, onerror=writable_retry)
