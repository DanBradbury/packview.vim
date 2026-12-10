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


def run(work, script, root='installed packages'):
    check = work / "check.vim"
    error = work / "error.txt"
    error.unlink(missing_ok=True)
    check.write_text("""set nocompatible nomore
execute 'set runtimepath^=' . fnameescape($PV_PROJECT)
let g:packview_config = $PV_WORK . '/manifest.json'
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
    proc = subprocess.run([VIM, "-Nu", "NONE", "-U", "NONE", "-i", "NONE",
                           "-n", "-es", "-S", str(check)], timeout=90,
                          env=dict(os.environ, PV_WORK=work.as_posix(),
                                   PV_ROOT=root, PV_PROJECT=PROJECT.as_posix()))
    if proc.returncode or error.exists():
        raise RuntimeError(error.read_text() if error.exists() else proc.returncode)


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
    run(work, """call assert_equal('missing', packview#Status()[0].state)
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
call assert_match('loaded', join(getline(1, '$')))
call assert_equal(2, tabpagenr('$'))
call assert_equal('PackviewSurface', &l:wincolor)
call assert_true(!empty(prop_list(1)))
call packview#Move(1)
call assert_match('base', getline('.'))
call packview#Focus()
call packview#Activate()
call assert_match('Source', getline(line('.') + 1))
call packview#Move(1)
call assert_match('tool', getline('.'))
call packview#Page('Profile')
call assert_match('slowest first', join(getline(1, '$')))
call packview#Page('Help')
call assert_match('Keyboard', join(getline(1, '$')))
call cursor(1, 1)
call search('Plugins (1)', 'cW')
call packview#Activate()
call assert_match('Loaded  (2)', join(getline(1, '$')))
call packview#Close()
call assert_equal(1, tabpagenr('$'))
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
    new = version(tool, impl + "\nlet g:new_version = 1")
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
    bundle = work / "fixture.bundle"
    git(base, "bundle", "create", str(bundle), "--all")
    manifest.write_text(json.dumps([dict(repo="fixture/base", branch="main")]))
    lock.unlink()
    os.environ.update(GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0=f"url.{bundle.as_posix()}.insteadOf",
                      GIT_CONFIG_VALUE_0="https://github.com/fixture/base")
    run(work, """PackviewInstall!
call assert_equal(1, g:base_runs)
call assert_equal('loaded', packview#Status()[0].state)
Packview
normal! 7G
call packview#Row('details')
close""", root="remote fixture")
    assert json.loads(lock.read_text())["base"]["repo"] == "https://github.com/fixture/base"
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
    directory = Path(tempfile.gettempdir()) / ("packview-" + uuid.uuid4().hex)
    directory.mkdir()
    try:
        main(directory)
        if len(sys.argv) > 2:
            real_plugins(directory, Path(sys.argv[2]))
    finally:
        def writable_retry(fn, path, error):
            os.chmod(path, stat.S_IWRITE)
            fn(path)
        shutil.rmtree(directory, onerror=writable_retry)
