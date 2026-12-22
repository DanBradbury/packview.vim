vim9script noclear

import autoload 'packview/colors.vim' as Colors
import autoload 'packview/discovery.vim' as Discovery

var specs: dict<dict<any>> = {}
var order: list<string> = []
var locks: dict<any> = {}
var active: dict<dict<any>> = {}
var failures: dict<string> = {}
var stubs: dict<string> = {}
var config = ''
var vimrc_path = ''
var root = ''
var lockfile = ''
var initialized = false
var panel = -1
var targets: dict<string> = {}
var buttons: list<dict<any>> = []
var expanded: dict<bool> = {}
var collapsed: dict<bool> = {}
var headings: dict<string> = {}
var discovered: list<dict<any>> = []
var schemes: dict<list<string>> = {}
var view = 'Plugins'
var painting = false
const manager = expand('<script>:p:h:h')->substitute('\\', '/', 'g')
var pending = false
var operation = ''
var worker: job
var poll_timer = -1
var progress_file = ''
var result_file = ''
var snapshot = ''
var marked: dict<bool> = {}
var managedMarks: dict<string> = {}
var sectionLines: dict<string> = {}
var sectionNames: dict<list<string>> = {}
# Branch and dirty state of dev checkouts, cached between dashboard repaints.
var devinfo: dict<dict<any>> = {}
var devGeneration = 0
var devJobs: dict<job> = {}
var devQueue: list<string> = []
var devTimer = -1
var skipped = ''
var checkWorkers: list<job> = []
var checkGeneration = 0
var checkInputs: dict<any> = {}
var previews: dict<any> = {}
var pendingChecks = 0
var managerJob: job
var managerResult = ''
var managerStatus: dict<string> = {}

def DefaultDir(): string
    return expand(has('win32') ? '~/vimfiles' : '~/.vim')
enddef

def Path(value: string): string
    return simplify(fnamemodify(expand(value), ':p'))->substitute('[/\\]$', '', '')
enddef

def ReadJson(path: string): any
    return json_decode(join(readfile(path), "\n"))
enddef

def Repo(src: string): string
    if src =~# '^[A-Za-z0-9_.-]\+/[A-Za-z0-9_.-]\+$'
        return 'https://github.com/' .. src
    elseif src =~# '^https://[^[:space:]]\+' || src =~# '^\%(/\|[A-Za-z]:[/\\]\)'
        return src
    endif
    throw 'Invalid repository (use owner/repo, HTTPS, or an absolute local path): ' .. src
enddef

export def Revision(value: any): bool
    return type(value) == v:t_string && (len(value) == 40 || len(value) == 64) && value =~# '^\x\+$'
enddef

def ReadLocks(path: string): dict<any>
    var data = filereadable(path) ? ReadJson(path) : {}
    if type(data) != v:t_dict
        throw 'Expected a JSON object in ' .. path
    endif
    for [name, item] in items(data)
        if type(item) != v:t_dict || !Revision(get(item, 'commit', '')) || type(get(item, 'repo', 0)) != v:t_string
            throw 'Invalid lock entry: ' .. name
        endif
    endfor
    return data
enddef

def Checkout(name: string, sha: string): string
    return root .. '/versions/' .. name .. '/' .. sha
enddef

def Package(name: string, sha: string): string
    return Checkout(name, sha) .. '/pack/packview/opt/pv_' .. name
enddef

def Locked(name: string, revisions: dict<any> = locks): string
    var entry = get(revisions, name, {})
    return get(entry, 'repo', '') ==# specs[name].repo ? get(entry, 'commit', '') : ''
enddef

# Called while holding the lock, never on the startup path. Include existing
# checkouts even when :PackviewInstall skipped all Git operations.
def SyncColors(revisions: dict<any>)
    if !has('unix')
        return
    endif
    var themes: dict<string> = {}
    for name in order
        if specs[name].enabled && !specs[name].dev
            var sha = Locked(name, revisions)
            if HasCheckout(name, sha) && isdirectory(Package(name, sha) .. '/colors')
                themes[name] = Package(name, sha)
            endif
        endif
    endfor
    Colors.Sync(DefaultDir() .. '/pack/packview/opt', root, themes)
enddef

def Visit(name: string, all: dict<dict<any>>, visited: dict<number>)
    if !has_key(all, name)
        throw 'Unknown dependency: ' .. name
    endif
    if get(visited, name, 0) == 1
        throw 'Dependency cycle at ' .. name
    elseif get(visited, name, 0) == 2
        return
    endif
    visited[name] = 1
    for dep in all[name].depends
        Visit(dep, all, visited)
        if all[name].enabled && !all[dep].enabled
            throw name .. ' depends on disabled plugin ' .. dep
        endif
    endfor
    visited[name] = 2
enddef

def RemoveStub(cmd: string)
    if has_key(stubs, cmd)
        if exists(':' .. cmd) == 2 && execute('command ' .. cmd) =~# 'packview#Trigger('
            execute 'delcommand ' .. cmd
        endif
        remove(stubs, cmd)
    endif
enddef

def Vimrc(): string
    if !empty($MYVIMRC) && Path($MYVIMRC) !=? Path($VIMRUNTIME .. '/defaults.vim')
        return Path($MYVIMRC)
    endif
    # Vim can leave $MYVIMRC unset for an explicit -u startup file.
    for i in range(len(v:argv) - 1)
        if v:argv[i] =~# '^-[A-Za-z]*u$' && index(['NONE', 'NORC', 'DEFAULTS'], v:argv[i + 1]) < 0
            return Path(v:argv[i + 1])
        endif
    endfor
    return Path(has('win32') ? '~/_vimrc' : '~/.vimrc')
enddef

def ConfigPath(): string
    if exists('g:packview_plugins')
        return ''
    endif
    var legacy = Path(get(g:, 'packview_config', DefaultDir() .. '/packview.json'))
    return exists('g:packview_config') || filereadable(legacy) ? legacy : ''
enddef

export def CompletePlugin(lead: string, line: string, pos: number): list<string>
    return filter(copy(order), (_, n) => specs[n].enabled && stridx(n, lead) == 0)
enddef

export def Reload(name: string = '')
    if empty(name)
        ApplyConfig([])
    elseif !has_key(active, name)
        Load(name, 'manual')
    else
        ReloadPlugin(name)
    endif
enddef

def ApplyConfig(toggles: list<string>)
    var nextconfig = ConfigPath()
    var nextroot = Path(get(g:, 'packview_root', DefaultDir() .. '/packview-data'))
    var nextlock = Path(get(g:, 'packview_lock', empty(nextconfig) ? DefaultDir() .. '/packview.lock' : nextconfig .. '.lock'))
    if initialized && (nextroot !=# root || nextlock !=# lockfile)
        throw 'Restart Vim to change the package root or lockfile'
    endif
    var raw = get(g:, 'packview_plugins', [])
    if !empty(nextconfig) && filereadable(nextconfig)
        raw = ReadJson(nextconfig)
    endif
    if type(raw) != v:t_list
        throw empty(nextconfig) ? 'Expected g:packview_plugins to be a List' : 'Expected a JSON array in ' .. nextconfig
    endif
    var next: dict<dict<any>> = {}
    var disabledFile = nextlock .. '.disabled'
    var disabled: list<string> = getftype(disabledFile) == '' ? [] : ReadJson(disabledFile)
    for toggle in toggles
        if !has_key(specs, toggle)
            throw 'Plugin is no longer declared: ' .. toggle
        endif
        var position = index(disabled, toggle)
        if specs[toggle].enabled && position < 0
            add(disabled, toggle)
        elseif !specs[toggle].enabled && position >= 0
            remove(disabled, position)
        endif
    endfor
    var names: list<string> = []
    var owners: dict<string> = {}
    var seenNames: dict<bool> = {}
    for item in raw
        if type(item) != v:t_dict || type(get(item, 'repo', 0)) != v:t_string
            throw 'Every plugin needs a repo string'
        endif
        for field in keys(item)
            if index(['repo', 'name', 'enabled', 'lazy', 'branch', 'commit', 'depends', 'commands', 'filetypes', 'dev'], field) < 0
                throw 'Unknown plugin option: ' .. field
            endif
        endfor
        var repo = Repo(item.repo)
        var name = get(item, 'name', fnamemodify(repo, ':t')->substitute('\.git$', '', ''))
        if type(name) != v:t_string || name !~# '^[A-Za-z0-9][A-Za-z0-9_.-]*$' || has_key(seenNames, tolower(name))
            throw 'Duplicate or invalid plugin name: ' .. string(name)
        endif
        seenNames[tolower(name)] = true
        var spec = extend({enabled: true, lazy: false, dev: false, branch: '', commit: '', commands: [], filetypes: [], depends: []}, copy(item))
        spec.repo = repo
        if type(spec.enabled) != v:t_bool || type(spec.lazy) != v:t_bool || type(spec.dev) != v:t_bool || type(spec.branch) != v:t_string || type(spec.commit) != v:t_string
            throw 'Invalid options for ' .. name
        endif
        if spec.branch != '' && (spec.commit != '' || spec.branch !~# '^[A-Za-z0-9_][A-Za-z0-9_./-]*$')
            throw 'Invalid or conflicting branch for ' .. name
        endif
        if index(toggles, name) >= 0 && !spec.enabled
            throw 'Enable ' .. name .. ' in your plugin declaration first'
        endif
        if index(disabled, name) >= 0
            spec.enabled = false
        endif
        if spec.commit != '' && !Revision(spec.commit)
            throw 'Expected full commit SHA for ' .. name
        endif
        for key in ['commands', 'filetypes', 'depends']
            if type(spec[key]) != v:t_list
                throw 'Expected list for ' .. name .. '.' .. key
            endif
            for value in spec[key]
                if type(value) != v:t_string || empty(value)
                    throw 'Expected nonempty strings in ' .. key
                endif
            endfor
        endfor
        for cmd in spec.commands
            if cmd !~# '^[A-Z][A-Za-z0-9]*$'
                throw 'Invalid command: ' .. cmd
            endif
            if spec.enabled
                if has_key(owners, cmd)
                    throw 'Duplicate trigger: ' .. cmd
                endif
                if !has_key(stubs, cmd) && !has_key(active, name) && exists(':' .. cmd) == 2
                    throw 'Command already exists: ' .. cmd
                endif
                owners[cmd] = name
            endif
        endfor
        next[name] = spec
        add(names, name)
    endfor
    var visited: dict<number> = {}
    for name in names
        Visit(name, next, visited)
    endfor
    var nextlocks = ReadLocks(nextlock)
    if !empty(toggles)
        for toggle in toggles
            if !has_key(next, toggle)
                throw 'Plugin is no longer declared: ' .. toggle
            endif
        endfor
        var tmp = disabledFile .. '.new-' .. getpid()
        try
            if writefile([json_encode(sort(disabled))], tmp, 's') != 0 || rename(tmp, disabledFile) != 0
                throw 'Cannot save disabled plugins: ' .. disabledFile
            endif
        finally
            delete(tmp)
        endtry
    endif
    for cmd in keys(stubs)
        RemoveStub(cmd)
    endfor
    specs = next
    order = names
    locks = nextlocks
    if !initialized
        vimrc_path = Vimrc()
    endif
    config = nextconfig
    root = nextroot
    lockfile = nextlock
    initialized = true
    ResetDevInfo()
    if get(g:, 'packview_worker', false)
        return
    endif
    for name in order
        var spec = specs[name]
        if !spec.enabled || has_key(active, name)
            continue
        endif
        for cmd in spec.commands
            execute $'command! -nargs=* -bang -bar -range {cmd} call packview#Trigger("{name}", "{cmd}", <q-args>, <q-bang>, <range>, <line1>, <line2>, <q-mods>)'
            stubs[cmd] = name
        endfor
        if !spec.lazy && empty(spec.commands) && empty(spec.filetypes) && (spec.dev || Ready(name))
            # A broken dev folder reports an error instead of staying quiet.
            TryLoad(name, 'startup/config')
        endif
    endfor
    OnFiletype(&filetype)
    if panel > 0 && bufloaded(panel)
        RefreshDiscovery()
        CheckUpdates()
    endif
    Refresh()
enddef

# The working folder a dev plugin loads from, or '' without g:packview_dev_path.
def DevDir(name: string): string
    var base = get(g:, 'packview_dev_path', '')
    return empty(base) ? '' : Path(Path(base) .. '/' .. name)
enddef

def DevError(name: string): string
    var dir = DevDir(name)
    return empty(dir) ? 'Set g:packview_dev_path to use dev for ' .. name
        : 'Dev folder missing for ' .. name .. ': ' .. dir
enddef

def HasCheckout(name: string, sha: string): bool
    return sha != '' && isdirectory(Package(name, sha) .. '/.git')
enddef

def Ready(name: string): bool
    if specs[name].dev
        var dir = DevDir(name)
        return !empty(dir) && isdirectory(dir)
    endif
    return HasCheckout(name, Locked(name))
enddef

def TryLoad(name: string, reason: string)
    try
        Load(name, reason)
    catch
        echohl ErrorMsg
        echomsg v:exception
        echohl None
    endtry
enddef

export def Load(name: string, reason: string)
    if !has_key(specs, name) || !specs[name].enabled
        throw 'Plugin absent or disabled: ' .. name
    endif
    if has_key(failures, name)
        if active[name].reason ==# 'reload'
            throw 'Retry :PackviewReload ' .. name .. ' after fixing: ' .. failures[name]
        endif
        throw 'Restart after load error: ' .. failures[name]
    endif
    if has_key(active, name)
        return
    endif
    if !Ready(name)
        throw specs[name].dev ? DevError(name) : 'Run :PackviewInstall for ' .. name
    endif
    for dep in specs[name].depends
        Load(dep, 'dependency of ' .. name)
    endfor
    for cmd in specs[name].commands
        RemoveStub(cmd)
    endfor
    var dir = specs[name].dev ? DevDir(name) : ''
    var sha = empty(dir) ? Locked(name) : 'dev'
    var start = reltime()
    active[name] = {commit: sha, repo: specs[name].repo, dir: dir, reason: reason, ms: 0.0, busy: true}
    try
        if empty(dir)
            var base = Checkout(name, sha)->substitute('\\', '/', 'g')
            &packpath = escape(base, ',') .. ',' .. &packpath
            execute 'packadd pv_' .. name
        else
            AddDev(dir)
        endif
        active[name].ms = reltimefloat(reltime(start)) * 1000
        Refresh()
    catch
        failures[name] = v:exception
        throw 'Loading ' .. name .. ' failed: ' .. v:exception
    finally
        active[name].busy = false
    endtry
enddef

def ReloadPlugin(name: string)
    var loaded = active[name]
    if !has_key(specs, name) || !specs[name].enabled
        throw 'Plugin absent or disabled: ' .. name
    endif
    if loaded.busy
        throw 'Already loading ' .. name
    endif
    if has_key(failures, name) && loaded.reason !=# 'reload'
        throw 'Restart after load error: ' .. failures[name]
    endif
    if !Current(name, loaded)
        throw 'Restart Vim to switch checkout for ' .. name
    endif
    if !Ready(name)
        throw specs[name].dev ? DevError(name) : 'Run :PackviewInstall for ' .. name
    endif
    var dir = specs[name].dev ? loaded.dir : Package(name, loaded.commit)
    var path = substitute(dir, '\\', '/', 'g')
    var start = reltime()
    loaded.busy = true
    loaded.reason = 'reload'
    try
        # Re-source only autoload modules Vim has already used.
        var prefix = resolve(path .. '/autoload')->substitute('\\', '/', 'g') .. '/'
        for script in getscriptinfo()
            var file = resolve(script.name)->substitute('\\', '/', 'g')
            if file =~# '\.vim$' && stridx(file, prefix) == 0 && filereadable(file)
                execute 'source ' .. fnameescape(file)
            endif
        endfor
        SourcePlugins(path)
        SourcePlugins(path .. '/after')
        if has_key(failures, name)
            remove(failures, name)
        endif
    catch
        failures[name] = v:exception
        throw 'Reloading ' .. name .. ' failed: ' .. v:exception
    finally
        loaded.busy = false
        loaded.ms = reltimefloat(reltime(start)) * 1000
        Refresh()
    endtry
enddef

def SourcePlugins(path: string)
    for file in globpath(escape(path, ','), 'plugin/**/*.vim', false, true)
        execute 'source ' .. fnameescape(file)
    endfor
enddef

# What :packadd does, for a plain folder that is not inside a package tree.
def AddDev(dir: string)
    var path = substitute(dir, '\\', '/', 'g')
    &runtimepath = escape(path, ',') .. ',' .. &runtimepath
    var after = isdirectory(path .. '/after')
    if after
        &runtimepath = &runtimepath .. ',' .. escape(path .. '/after', ',')
    endif
    SourcePlugins(path)
    if after && v:vim_did_enter
        SourceAfter(path)
    elseif after
        # Vim's own after/plugin pass may or may not still be ahead of us.
        # Look again once startup is over and source only what it missed.
        execute $'autocmd VimEnter * ++once call packview#SourceAfter({string(path)})'
    endif
    augroup filetypedetect
        for file in globpath(escape(path, ','), 'ftdetect/*.vim', false, true)
            execute 'source ' .. fnameescape(file)
        endfor
    augroup END
enddef

export def SourceAfter(path: string)
    var done = mapnew(getscriptinfo(), (_, s) => resolve(s.name)->substitute('\\', '/', 'g'))
    for file in globpath(escape(path, ','), 'after/plugin/**/*.vim', false, true)
        if index(done, resolve(file)->substitute('\\', '/', 'g'), 0, has('win32') == 1) < 0
            execute 'source ' .. fnameescape(file)
        endif
    endfor
enddef

export def OnFiletype(ft: string)
    if empty(ft)
        return
    endif
    var loaded_now = false
    for name in order
        if specs[name].enabled && index(specs[name].filetypes, ft) >= 0 && Ready(name) && !has_key(active, name)
            TryLoad(name, 'filetype ' .. ft)
            loaded_now = loaded_now || (has_key(active, name) && !has_key(failures, name))
        endif
    endfor
    if loaded_now
        # Stock handlers may have run before this package joined runtimepath.
        for group in ['filetypeplugin', 'filetypeindent']
            if exists('#' .. group .. '#FileType')
                execute 'doautocmd <nomodeline> ' .. group .. ' FileType ' .. fnameescape(ft)
            endif
        endfor
    endif
enddef

export def Trigger(name: string, cmd: string, args: string, bang: string, count: number, first: number, last: number, mods: string)
    Load(name, 'command ' .. cmd)
    if exists(':' .. cmd) != 2
        throw name .. ' did not define :' .. cmd
    endif
    var prefix = count == 0 ? '' : (count == 1 ? string(last) : $'{first},{last}')
    execute mods .. ' :' .. prefix .. cmd .. bang .. ' ' .. args
enddef

def Git(args: list<string>): string
    return RunGit(args, '')
enddef

def RunGit(args: list<string>, stdin: string): string
    var out = tempname()
    var err = tempname()
    var job: job
    var output: string
    try
        var git = has('win32') ? ['git', '-c', 'core.longpaths=true'] : ['git']
        job = job_start(git + args, {out_io: 'file', out_name: out, err_io: 'file', err_name: err,
            in_io: empty(stdin) ? 'null' : 'file', in_name: stdin, env: {GIT_TERMINAL_PROMPT: '0'}})
        if job_status(job) ==# 'fail'
            throw 'Cannot start Git'
        endif
        while job_status(job) ==# 'run'
            sleep 10m
        endwhile
        if job_info(job).exitval != 0
            throw 'Git ' .. args[0] .. ': ' .. join(readfile(err), ' ')
        endif
        output = join(readfile(out), "\n")
    finally
        if job_status(job) ==# 'run'
            job_stop(job, 'kill')
        endif
        delete(out)
        delete(err)
    endtry
    return output
enddef

# Read from the requested tree, never the default branch or a working-tree symlink.
def ConfigureSparseCheckout(target: string, sha: string): bool
    var git = ['-C', target]
    var entry = Git(git + ['ls-tree', sha, '--', '.packviewignore'])
    if empty(entry)
        return false
    endif
    if entry !~# '^100[0-7]\{3} blob '
        throw '.packviewignore must be a regular file'
    endif

    # Git sparse checkout uses gitignore syntax with the opposite polarity.
    var patterns = ['/*']
    var contents = Git(git + ['cat-file', 'blob', sha .. ':.packviewignore'])
    for line in split(substitute(contents, '^\%uFEFF', '', ''), "\n")
        if line =~# '^\s*$\|^#' || line ==# '!'
            continue
        endif
        add(patterns, line[0] ==# '!' ? strpart(line, 1) : '!' .. line)
    endfor
    if len(patterns) == 1
        return false
    endif

    var input = tempname()
    try
        writefile(patterns, input)
        RunGit(git + ['sparse-checkout', 'set', '--no-cone', '--stdin'], input)
    finally
        delete(input)
    endtry
    return true
enddef

def InstallSubmodules(target: string, sparse: bool)
    var paths: list<string> = []
    if sparse
        # An unrestricted submodule update also initializes skipped gitlinks.
        var entries = Git(['-C', target, '-c', 'core.quotePath=false', 'ls-files', '--stage', '-t'])
        for entry in split(entries, "\n")
            if entry =~# '^H 160000 '
                add(paths, split(entry, "\t")[1])
            endif
        endfor
        if empty(paths)
            return
        endif
    endif
    Git(['-C', target, '--literal-pathspecs', 'submodule', 'update', '--init', '--recursive', '--'] + paths)
enddef

def InstallVersion(name: string, sha: string)
    var dest = Checkout(name, sha)
    var installed = Package(name, sha)
    if isdirectory(installed .. '/.git')
        if Git(['-C', installed, 'rev-parse', 'HEAD']) !=# sha || !empty(Git(['-C', installed, 'status', '--porcelain', '--untracked-files=no']))
            throw 'Managed checkout has local changes or a different HEAD: ' .. installed
        endif
        return
    endif
    mkdir(fnamemodify(dest, ':h'), 'p')
    var stage = root .. '/.stage-' .. getpid()
    if isdirectory(stage) || isdirectory(dest)
        throw 'Inspect incomplete directory: ' .. dest
    endif
    var packdir = stage .. '/pack/packview/opt'
    mkdir(packdir, 'p')
    var target = packdir .. '/pv_' .. name
    try
        var source = specs[name].repo
        if isdirectory(source)
            # Bundle local repositories so the managed checkout is independent
            # of source worktrees, alternates and filesystem hard links.
            var bundle = stage .. '/source.bundle'
            Git(['-C', source, 'bundle', 'create', bundle, '--all'])
            Git(['clone', '--no-checkout', '--', bundle, target])
            Git(['-C', target, 'remote', 'set-url', 'origin', source])
            delete(bundle)
        else
            Git(['clone', '--filter=blob:none', '--no-checkout', '--', source, target])
        endif
        var sparse = ConfigureSparseCheckout(target, sha)
        Git(['-C', target, 'checkout', '--detach', sha])
        if filereadable(target .. '/.gitmodules')
            InstallSubmodules(target, sparse)
        endif
        if isdirectory(target .. '/doc') && !empty(glob(target .. '/doc/*.txt')) && !filereadable(target .. '/doc/tags')
            execute 'helptags ' .. fnameescape(target .. '/doc')
        endif
        if Git(['-C', target, 'rev-parse', 'HEAD']) !=# sha || (!isdirectory(dest) && rename(stage, dest) != 0)
            throw 'Could not publish checkout for ' .. name
        endif
    finally
        if isdirectory(stage)
            delete(stage, 'rf')
        endif
    endtry
enddef

def LockGuard(): string
    mkdir(fnamemodify(lockfile, ':h'), 'p')
    var guard = lockfile .. '.busy'
    if isdirectory(guard) || mkdir(guard) != 1
        throw 'Another sync owns ' .. guard
    endif
    return guard
enddef

def WriteLocks(updated: dict<any>)
    var tmp = lockfile .. '.new-' .. getpid()
    try
        var entries: list<string> = []
        for key in sort(keys(updated))
            add(entries, '  ' .. json_encode(key) .. ': ' .. json_encode({repo: updated[key].repo, commit: updated[key].commit}))
        endfor
        var contents = ['{'] + (empty(entries) ? [] : split(join(entries, ",\n"), "\n")) + ['}']
        if writefile(contents, tmp, 's') != 0 || rename(tmp, lockfile) != 0
            throw 'Cannot write lockfile: ' .. lockfile
        endif
    finally
        delete(tmp)
    endtry
enddef

def TargetRevision(spec: dict<any>): string
    if !empty(spec.commit)
        return spec.commit
    endif
    var ref = empty(spec.branch) ? 'HEAD' : 'refs/heads/' .. spec.branch
    var sha = isdirectory(spec.repo)
        ? Git(['-C', spec.repo, 'rev-parse', '--verify', ref .. '^{commit}'])
        : matchstr(Git(['ls-remote', '--exit-code', '--', spec.repo, ref]), '^\x\+\ze\s')
    if !Revision(sha)
        throw 'Unable to resolve ' .. ref .. ' for ' .. spec.repo
    endif
    return sha
enddef

# The background Vim resolves exactly the revision an update would install.
export def CheckWorker()
    var results: dict<any> = {}
    for [name, spec] in items(ReadJson($PACKVIEW_CHECK))
        try
            var sha = TargetRevision(spec)
            if sha ==? spec.base
                continue
            endif
            results[name] = []
            var git = ['-C', spec.dir]
            if isdirectory(spec.repo)
                git = ['-C', spec.repo]
            else
                Git(git + ['fetch', '--filter=blob:none', '--no-tags', '--no-write-fetch-head', '--', spec.repo, sha])
            endif
            var format = '--format=%h%x09%ar%x09%s'
            var log = Git(git + ['log', '-6', format, spec.base .. '..' .. sha, '--'])
            if empty(log)
                log = Git(git + ['log', '-1', format, sha, '--'])
            endif
            results[name] = split(log, "\n")
        catch
            if !has_key(results, name)
                results[name] = v:null
            endif
        endtry
    endfor
    writefile([json_encode(results)], $PACKVIEW_RESULT)
enddef

def CheckUpdates(force: bool = false)
    var inputs: dict<any> = {}
    for name in order
        var spec = specs[name]
        if !spec.dev && Ready(name)
            var base = Locked(name)
            inputs[name] = {repo: spec.repo, branch: spec.branch, commit: spec.commit,
                base: base, dir: Package(name, base)}
        endif
    endfor
    if inputs ==# checkInputs && (!force || pendingChecks > 0)
        return
    endif
    var todo = inputs
    # Installing missing plugins only adds inputs. Keep existing results and
    # let any running checks finish before starting the new batch.
    if !force && empty(filter(copy(checkInputs), (name, spec) => get(inputs, name, {}) !=# spec))
        if pendingChecks > 0
            return
        endif
        todo = filter(copy(inputs), (name, _) => !has_key(checkInputs, name))
    else
        previews = {}
    endif
    checkGeneration += 1
    checkInputs = inputs
    for child in checkWorkers
        if job_status(child) ==# 'run'
            job_stop(child)
        endif
    endfor
    checkWorkers = []
    # Bound concurrent Git operations and amortize Vim startup across plugins.
    pendingChecks = min([4, len(todo)])
    var batches: list<dict<any>> = []
    for i in range(pendingChecks)
        add(batches, {})
    endfor
    var index = 0
    for [name, spec] in items(todo)
        batches[index % pendingChecks][name] = spec
        index += 1
    endfor
    for batch in batches
        StartCheck(batch, checkGeneration)
    endfor
enddef

def WorkerCommand(): list<string>
    return [v:progpath, '-f', '-Nu', 'NONE', '-U', 'NONE', '-i', 'NONE', '-n', '-es',
        '-S', manager .. '/autoload/packview_worker.vim']
enddef

def StartCheck(inputs: dict<any>, generation: number)
    var request = tempname()
    var result = tempname()
    var env = {PACKVIEW_CHECK: request, PACKVIEW_RESULT: result, PACKVIEW_MANAGER: manager, PACKVIEW_MODE: 'check'}
    try
        writefile([json_encode(inputs)], request)
        var childJob = job_start(WorkerCommand(), {env: env, exit_cb: (child, code) => {
                try
                    if generation == checkGeneration
                        try
                            extend(previews, code == 0 ? ReadJson(result) : mapnew(inputs, (_, _) => v:null))
                        catch
                            extend(previews, mapnew(inputs, (_, _) => v:null))
                        endtry
                        pendingChecks -= 1
                        if pendingChecks == 0
                            if panel > 0 && bufloaded(panel)
                                CheckUpdates()
                            endif
                            Refresh()
                        endif
                    endif
                finally
                    delete(request)
                    delete(result)
                endtry
            }})
        if job_status(childJob) ==# 'fail'
            throw 'Could not start update check'
        endif
        add(checkWorkers, childJob)
    catch
        pendingChecks -= 1
        extend(previews, mapnew(inputs, (_, _) => v:null))
        delete(request)
        delete(result)
    endtry
enddef

export def Sync(mode: string, selected: list<string>)
    Reload()
    if !empty(config) && !filereadable(config)
        throw 'Create a plugin manifest at ' .. config
    endif
    for name in selected
        if !has_key(specs, name) || !specs[name].enabled
            throw 'Unknown or disabled plugin: ' .. name
        endif
    endfor
    var background = get(g:, 'packview_worker', false)
    var installed = 0
    mkdir(root, 'p')
    var guard = LockGuard()
    try
        var updated = ReadLocks(lockfile)
        var writeLock = false
        for name in order
            var spec = specs[name]
            # Dev plugins belong to the user: never touch them or their lock entry.
            if !spec.enabled || spec.dev || (!empty(selected) && index(selected, name) < 0)
                continue
            endif
            var old = get(updated, name, {})
            var sha = get(old, 'repo', '') ==# spec.repo ? get(old, 'commit', '') : ''
            if mode ==# 'restore' && empty(sha)
                throw 'Missing matching lock entry for ' .. name .. '. Run :PackviewInstall to record a local revision.'
            endif
            if mode !=# 'update' && !empty(sha) && !empty(spec.commit) && spec.commit !=# sha
                throw 'Pin differs from lock: run :PackviewUpdate ' .. name
            endif
            if mode ==# 'install' && HasCheckout(name, sha)
                continue
            endif
            if background
                writefile([mode .. ' ' .. name], $PACKVIEW_PROGRESS)
            endif
            if empty(sha) || mode ==# 'update'
                sha = TargetRevision(spec)
                writeLock = true
            endif
            InstallVersion(name, sha)
            installed += 1
            updated[name] = {repo: spec.repo, commit: sha}
        endfor
        if writeLock
            WriteLocks(updated)
        endif
        SyncColors(updated)
    finally
        delete(guard, 'd')
    endtry
    if mode ==# 'install'
        var summary = installed == 0 ? 'No missing plugins'
            : printf('Installed %d plugin%s', installed, installed == 1 ? '' : 's')
        if background
            writefile([summary], $PACKVIEW_RESULT)
        else
            operation = summary
            echomsg 'Packview: ' .. summary
        endif
    endif
    Reload()
    var notice = SkippedDev(selected)
    if !empty(notice) && !background
        echomsg 'Packview ' .. notice
    endif
enddef

def SkippedDev(selected: list<string>): string
    var names = filter(copy(order), (_, n) => specs[n].enabled && specs[n].dev
        && (empty(selected) || index(selected, n) >= 0))
    return empty(names) ? '' : 'skipped dev: ' .. join(names, ', ')
enddef

def Poll(timer: number)
    if pending && filereadable(progress_file)
        var lines = readfile(progress_file)
        if !empty(lines) && operation !=# lines[0]
            operation = lines[0]
            Refresh()
        endif
    endif
enddef

def Finished(child: job, code: number)
    pending = false
    timer_stop(poll_timer)
    try
        if code != 0
            var message = filereadable(result_file) ? join(readfile(result_file), ' ') : 'Worker exited ' .. code
            throw message
        endif
        operation = 'Sync complete'
        if filereadable(result_file)
            var summary = join(readfile(result_file), ' ')
            operation ..= ' · ' .. summary
            echomsg 'Packview: ' .. summary
        endif
        Reload()
        if !empty(skipped)
            operation ..= ' · ' .. skipped
            echomsg 'Packview ' .. skipped
        endif
    catch
        operation = 'Sync error: ' .. v:exception
        echohl ErrorMsg
        echomsg operation
        echohl None
    finally
        if !empty(snapshot)
            delete(snapshot)
            snapshot = ''
        endif
        delete(result_file)
        delete(progress_file)
        Refresh()
    endtry
enddef

export def Run(mode: string, names: list<string>, bang: string)
    if pending
        throw 'A Packview operation is already running'
    endif
    var selected = names
    if mode ==# 'update' && empty(names) && panel > 0 && bufloaded(panel)
        Reload()
        if pendingChecks > 0
            echomsg 'Packview is checking for updates. Retry when the check finishes.'
            return
        endif
        # A list (even without history) means the target changed. Failed checks
        # are null, and passing an empty selection to Sync would update all.
        selected = filter(copy(order), (_, name) => specs[name].enabled
            && type(get(previews, name, v:null)) == v:t_list)
        if empty(selected)
            echomsg 'Packview: no confirmed updates for enabled plugins'
            return
        endif
    elseif bang !=# '!'
        Reload()
    endif
    if bang ==# '!'
        Sync(mode, selected)
        return
    endif
    if !empty(config) && !filereadable(config)
        throw 'Create a plugin manifest at ' .. config
    endif
    skipped = SkippedDev(selected)
    result_file = tempname()
    progress_file = tempname()
    var env = {PACKVIEW_CONFIG: config, PACKVIEW_ROOT: root, PACKVIEW_LOCK: lockfile,
        PACKVIEW_MODE: mode, PACKVIEW_NAMES: json_encode(selected), PACKVIEW_MANAGER: manager,
        PACKVIEW_PROGRESS: progress_file, PACKVIEW_RESULT: result_file}
    try
        if empty(config)
            snapshot = tempname()
            if writefile([json_encode(get(g:, 'packview_plugins', []))], snapshot) != 0
                throw 'Cannot save plugin list for worker'
            endif
            env.PACKVIEW_CONFIG = snapshot
        endif
        worker = job_start(WorkerCommand(), {env: env, exit_cb: Finished, stoponexit: ''})
        if job_status(worker) ==# 'fail'
            throw 'Could not start Packview worker'
        endif
    catch
        if !empty(snapshot)
            delete(snapshot)
            snapshot = ''
        endif
        throw 'Starting Packview worker failed: ' .. v:exception
    endtry
    pending = true
    operation = 'Starting ' .. mode
    poll_timer = timer_start(200, Poll, {repeat: -1})
    Refresh()
enddef

def ManagerBranch(git: list<string>): list<string>
    var format = '%(HEAD)%(refname)%09%(objectname)%09%(upstream:remotename)%09%(upstream:remoteref)%09%(upstream)'
    var branches = Git(git + ['for-each-ref', '--format=' .. format, 'refs/heads'])
    return split(matchstr(split(branches, "\n"), '^\*'), "\t", true)
enddef

# The manager is a native Git checkout, independent of declarations and locks.
export def ManagerRevision(apply: bool): dict<string>
    if empty(getftype(manager .. '/.git'))
        throw 'Packview self-update requires a Git clone'
    endif
    # Explicit paths prevent Git from walking up into a dotfiles repository.
    var git = ['-C', manager, '--git-dir=.git', '--work-tree=.']
    var current = ManagerBranch(git)
    if len(current) != 5 || empty(current[2]) || current[2] ==# '.'
            || current[3] !~# '^refs/heads/' || current[4] !~# '^refs/remotes/'
        if !apply
            return {}
        endif
        throw 'Packview self-update requires a branch tracking a remote branch'
    endif
    var [_, base, remote, ref, upstream] = current
    Git(git + ['fetch', '--no-tags', '--no-recurse-submodules', '--no-write-fetch-head', '--', remote, ref])
    var target = Git(git + ['rev-parse', '--verify', upstream .. '^{commit}'])
    var counts = split(Git(git + ['rev-list', '--left-right', '--count', base .. '...' .. target]))
    if counts[1] ==# '0'
        return apply ? {state: 'current', message: 'Packview is up to date'} : {}
    endif
    if counts[0] !=# '0'
        throw 'Packview and its upstream have diverged. Resolve the branches manually.'
    endif
    if !apply
        var latest = Git(git + ['log', '-1', '--format=%h %s', target, '--'])
        return {state: 'available', message: latest}
    endif
    if ManagerBranch(git) !=# current
        throw 'Packview branch changed during update. Retry.'
    endif
    if !empty(Git(git + ['status', '--porcelain', '--untracked-files=normal']))
        throw 'Packview has local changes. Commit or stash them before updating.'
    endif
    Git(git + ['merge', '--ff-only', '--no-autostash', '--no-overwrite-ignore', target])
    return {state: 'updated', message: $'Packview updated to {target[: 7]}. Restart Vim to use it.'}
enddef

def StartManagerJob(apply: bool)
    var result = tempname()
    managerResult = result
    var env = {PACKVIEW_MANAGER: manager, PACKVIEW_RESULT: result,
        PACKVIEW_MODE: apply ? 'self-update' : 'self-check'}
    managerJob = job_start(WorkerCommand(), {env: env, stoponexit: apply ? '' : 'term',
        exit_cb: (_, code) => {
            try
                # An explicit update supersedes an in-flight dashboard check.
                if result !=# managerResult
                    return
                endif
                if apply
                    pending = false
                endif
                if code != 0
                    var reason = filereadable(result) ? readfile(result)[0] : 'Worker exited ' .. code
                    throw (apply ? 'Packview update failed: ' : 'Packview check failed: ') .. reason
                endif
                managerStatus = ReadJson(result)
            catch
                managerStatus = {state: 'error', message: v:exception}
            finally
                delete(result)
            endtry
            if apply
                echomsg managerStatus.message
            endif
            Refresh()
        }})
    if job_status(managerJob) ==# 'fail'
        managerStatus = {state: 'error', message: 'Could not start Packview self-update worker'}
        if apply
            throw managerStatus.message
        endif
        return
    endif
    if apply
        pending = true
        managerStatus = {state: 'updating', message: 'Updating Packview…'}
    else
        managerStatus = {state: 'checking', message: 'Checking Packview for updates…'}
    endif
enddef

export def SelfUpdate(bang: string)
    if pending
        throw 'A Packview operation is already running'
    endif
    if get(managerStatus, 'state', '') ==# 'updated'
        echomsg managerStatus.message
        return
    endif
    if bang ==# '!'
        managerResult = ''
        pending = true
        try
            managerStatus = ManagerRevision(true)
            echomsg managerStatus.message
        catch
            managerStatus = {state: 'error', message: 'Packview update failed: ' .. v:exception}
            throw managerStatus.message
        finally
            pending = false
            Refresh()
        endtry
    else
        StartManagerJob(true)
        Refresh()
    endif
enddef

def Current(name: string, loaded: dict<any>): bool
    var spec = specs[name]
    return spec.repo ==# loaded.repo && (spec.dev
        ? loaded.commit ==# 'dev' && DevDir(name) ==# loaded.dir
        : loaded.commit ==# Locked(name))
enddef

def ManagedStatus(): list<dict<any>>
    var rows: list<dict<any>> = []
    for name in order + filter(keys(active), (_, n) => !has_key(specs, n))->sort()
        var loaded = get(active, name, {})
        var enabled = has_key(specs, name) && specs[name].enabled
        var sha = has_key(specs, name) ? Locked(name) : ''
        var dev = has_key(specs, name) && specs[name].dev
        var dir = dev ? DevDir(name) : ''
        var state = ''
        if has_key(failures, name)
            state = loaded.reason ==# 'reload' ? 'reload error' : 'load error; restart'
        elseif !empty(loaded) && (!enabled || !Current(name, loaded))
            state = 'restart required'
        elseif !enabled
            state = 'disabled'
        elseif !empty(loaded)
            state = 'loaded'
        elseif Ready(name)
            state = 'waiting'
        else
            state = 'missing'
        endif
        var why = get(loaded, 'reason', '')
        if state ==# 'waiting'
            why = join(specs[name].commands + specs[name].filetypes, ', ')
            if empty(why)
                why = 'manual/dependency'
            endif
        elseif state ==# 'missing' && dev
            why = DevError(name)
        endif
        add(rows, {name: name, state: state, enabled: enabled, locked: sha, loaded: get(loaded, 'commit', ''), reason: get(failures, name, why), ms: get(loaded, 'ms', 0.0), dev: dir})
    endfor
    return rows
enddef

def InstalledPackages(name: string): list<string>
    var packages: list<string> = []
    var base = root .. '/versions/' .. name
    if name !~# '^[A-Za-z0-9][A-Za-z0-9_.-]*$' || getftype(base) !=# 'dir'
        return packages
    endif
    for sha in readdir(base)
        if !Revision(sha)
            continue
        endif
        var path = Package(name, sha)
        if getftype(path .. '/.git') !=# 'dir'
            continue
        endif
        # Check every wrapper: on Windows a junction can occur mid-path.
        var parent = path
        while parent !=# root && getftype(parent) ==# 'dir'
                && resolve(parent)->substitute('\\', '/', 'g') ==# substitute(parent, '\\', '/', 'g')
            parent = strpart(parent, 0, strridx(parent, '/'))
        endwhile
        if parent ==# root
            add(packages, path)
        endif
    endfor
    return packages
enddef

# Scan on dashboard open and config changes, not on each worker redraw.
def RefreshDiscovery()
    discovered = Discover()
    schemes = {}
    for name in order
        var sha = Locked(name)
        var dir = specs[name].dev ? DevDir(name) : (empty(sha) ? '' : Package(name, sha))
        if empty(dir) || !isdirectory(dir .. '/colors')
            continue
        endif
        var files = globpath(escape(dir, ','), 'colors/*.vim', true, true)
        var names = mapnew(filter(files, (_, f) => filereadable(f)), (_, f) => fnamemodify(f, ':t:r'))
        if !empty(names)
            schemes[name] = sort(names)
        endif
    endfor
enddef

def Discover(): list<dict<any>>
    var rows = Discovery.Scan(root, manager)
    var versions = root .. '/versions'
    if getftype(versions) !=# 'dir'
        return rows
    endif
    var inUse = mapnew(keys(specs) + keys(active), (_, n) => tolower(n))
    for name in readdir(versions)
        if index(inUse, tolower(name)) >= 0
            continue
        endif
        var packages = InstalledPackages(name)
        if !empty(packages)
            add(rows, {id: 'orphan/' .. name, name: name, path: versions .. '/' .. name,
                packages: packages, state: 'orphan', reason: 'no longer declared', loaded: '', locked: '', ms: 0.0})
        endif
    endfor
    return rows
enddef

def RemovePackageDir(path: string)
    var entries = readdirex(path)
    # Keep .git until last so an interrupted cleanup is still discoverable.
    sort(entries, (a, b) => (a.name ==# '.git' ? 1 : 0) - (b.name ==# '.git' ? 1 : 0))
    for entry in entries
        var child = path .. (has('win32') ? '\' : '/') .. entry.name
        if entry.type ==# 'dir'
            RemovePackageDir(child)
        else
            # Git object files can have the Windows read-only attribute.
            if has('win32') && entry.type ==# 'file' && filewritable(child) == 0
                setfperm(child, 'rw-------')
            endif
            if delete(child, index(['linkd', 'junction'], entry.type) >= 0 ? 'd' : '') != 0
                throw 'Cannot remove ' .. child
            endif
        endif
    endfor
    if delete(path, 'd') != 0
        throw 'Cannot remove ' .. path
    endif
enddef

def RemoveCheckout(path: string)
    var target = path
    if has('win32')
        # Git packfiles can exceed MAX_PATH beneath a versioned checkout.
        target = tr(path, '/', '\')
        if target !~# '^\\\\?\\'
            target = stridx(target, '\\') == 0 ? '\\?\UNC\' .. strpart(target, 2) : '\\?\' .. target
        endif
    endif
    RemovePackageDir(target)
    var parent = fnamemodify(path, ':h')
    # Remove only empty wrappers, ending at versions/<name>.
    for depth in range(5)
        if !empty(readdir(parent)) || delete(parent, 'd') != 0
            break
        endif
        parent = fnamemodify(parent, ':h')
    endfor
enddef

export def Clean(selected: string = '')
    Reload()
    var candidates = filter(copy(discovered), (_, row) => row.state ==# 'orphan'
        && (empty(selected) || row.id ==# selected))
    Uninstall(candidates, [])
enddef

def DisabledInstalls(names: list<string>): list<dict<any>>
    var candidates: list<dict<any>> = []
    for name in names
        if !has_key(specs, name) || specs[name].enabled || has_key(active, name) || has_key(failures, name)
            throw 'Plugin is no longer safely disabled: ' .. name
        endif
        var packages = InstalledPackages(name)
        if !empty(packages)
            add(candidates, {name: name, packages: packages})
        endif
    endfor
    return candidates
enddef

def Uninstall(candidates: list<dict<any>>, disabledNames: list<string>)
    if empty(candidates)
        operation = empty(disabledNames) ? 'No undeclared Packview installs to clean' : 'No installed revisions for the selected plugins'
        Refresh()
        return
    endif
    var lines = ['Uninstall these Packview plugins?']
    for row in candidates
        var count = len(row.packages)
        add(lines, printf('  %s (%d checkout%s)', row.name, count, count == 1 ? '' : 's'))
    endfor
    add(lines, 'Delete the listed checkouts, including local changes? [y/N] ')
    if index(['y', 'yes'], tolower(input(join(lines, "\n")))) < 0
        return
    endif
    var guard = LockGuard()
    try
        Reload()
        var current = empty(disabledNames)
            ? filter(copy(candidates), (_, row) => index(discovered, row) >= 0)
            : DisabledInstalls(disabledNames)
        if current !=# candidates
            throw 'Cleanup list changed. Review it again before uninstalling.'
        endif
        for row in candidates
            for path in row.packages
                RemoveCheckout(path)
            endfor
        endfor
        SyncColors(locks)
        operation = 'Uninstalled ' .. join(mapnew(candidates, (_, row) => row.name), ', ')
        filter(managedMarks, (name, _) => index(disabledNames, name) < 0)
    finally
        delete(guard, 'd')
        RefreshDiscovery()
        Refresh()
    endtry
enddef

export def Status(): list<dict<any>>
    return ManagedStatus() + Discover()
enddef

const menu = [['Install', 'I'], ['Update', 'U'], ['Restore', 'R'], ['Clean', 'C'], ['Reload', 'E'], ['Profile', 'P'], ['Help', '?']]

def Palette()
    var basic = (has('win32') && !has('gui_running') && !&termguicolors) || str2nr(&t_Co) < 256
    execute 'highlight default PackviewBrand guifg=#171925 guibg=#ffa77d gui=bold ' .. (basic ? 'ctermfg=Black ctermbg=Yellow' : 'ctermfg=16 ctermbg=215') .. ' cterm=bold'
    execute 'highlight default PackviewChip guifg=#d4d9ef guibg=#35394f ' .. (basic ? 'ctermfg=White ctermbg=DarkBlue' : 'ctermfg=253 ctermbg=238')
    execute 'highlight default PackviewActive guifg=#18222a guibg=#8bd5ca gui=bold ' .. (basic ? 'ctermfg=Black ctermbg=Cyan' : 'ctermfg=16 ctermbg=116') .. ' cterm=bold'
    execute 'highlight default PackviewKey guifg=#82d9ff guibg=#35394f ' .. (basic ? 'ctermfg=Cyan ctermbg=DarkBlue' : 'ctermfg=117 ctermbg=238')
    execute 'highlight default PackviewActiveKey guifg=#194d66 guibg=#8bd5ca gui=bold ' .. (basic ? 'ctermfg=DarkBlue ctermbg=Cyan' : 'ctermfg=24 ctermbg=116') .. ' cterm=bold'
    highlight default PackviewHeader gui=bold cterm=bold
    highlight default link PackviewTeal Type
    highlight default link PackviewAccent Function
    highlight default link PackviewMuted Comment
    highlight default link PackviewWarn WarningMsg
    for tone in ['Brand', 'Chip', 'Key', 'Active', 'ActiveKey', 'Header', 'Teal', 'Accent', 'Muted', 'Warn']
        var name = 'Packview' .. tone
        if empty(prop_type_get(name, {bufnr: panel}))
            prop_type_add(name, {bufnr: panel, highlight: name})
        endif
    endfor
enddef

# Each row is assembled from text spans. Vim properties use byte offsets;
# display width determines when a toolbar button moves to the next line.
def Span(lines: list<string>, marks: list<dict<any>>, value: string, tone: string)
    var col = strlen(lines[-1]) + 1
    lines[-1] ..= value
    if !empty(value) && !empty(tone)
        add(marks, {line: len(lines), col: col, length: strlen(value), type: 'Packview' .. tone})
    endif
enddef

def ResetDevInfo()
    devGeneration += 1
    if devTimer >= 0
        timer_stop(devTimer)
        devTimer = -1
    endif
    for child in values(devJobs)
        if job_status(child) ==# 'run'
            job_stop(child)
        endif
    endfor
    devJobs = {}
    devQueue = []
    devinfo = {}
enddef

def ParseDevInfo(lines: list<string>): dict<any>
    var branch = ''
    var changed = false
    for line in lines
        if line =~# '^# branch\.head '
            branch = strpart(line, strlen('# branch.head '))
        elseif line !~# '^# '
            changed = true
            break
        endif
    endfor
    if empty(branch)
        return {}
    endif
    if branch ==# '(detached)'
        branch = 'detached'
    endif
    var label = branch
    if strdisplaywidth(branch) > 20
        label = strcharpart(branch, 0, 19)
        while strdisplaywidth(label .. '…') > 20
            label = strcharpart(label, 0, strchars(label) - 1)
        endwhile
        label ..= '…'
    endif
    return {branch: branch, label: label, changed: changed}
enddef

def StartDevCheck(dir: string, generation: number)
    var out = tempname()
    try
        var git = has('win32') ? ['git', '-c', 'core.longpaths=true'] : ['git']
        var childJob = job_start(git + ['--no-optional-locks', '-C', dir, 'status',
            '--porcelain=v2', '--branch', '--no-ahead-behind'], {
            out_io: 'file', out_name: out, err_io: 'null', in_io: 'null',
            env: {GIT_TERMINAL_PROMPT: '0'}, exit_cb: (child, code) => {
                try
                    if generation == devGeneration
                        remove(devJobs, dir)
                        if code == 0 && filereadable(out)
                            devinfo[dir] = ParseDevInfo(readfile(out))
                        endif
                        PumpDevChecks()
                        if empty(devJobs)
                            Refresh()
                        endif
                    endif
                finally
                    delete(out)
                endtry
            }})
        if job_status(childJob) ==# 'fail'
            delete(out)
            return
        endif
        devJobs[dir] = childJob
    catch
        delete(out)
    endtry
enddef

def PumpDevChecks()
    if panel <= 0 || empty(win_findbuf(panel))
        devQueue = []
        return
    endif
    while !empty(devQueue) && len(devJobs) < 4
        StartDevCheck(remove(devQueue, -1), devGeneration)
    endwhile
enddef

def DevBranchWidth(group: list<dict<any>>): number
    var width = 0
    for row in group
        var dir = get(row, 'dev', '')
        if !empty(dir)
            if !has_key(devinfo, dir)
                devinfo[dir] = {}
                if !empty(getftype(dir .. '/.git'))
                    add(devQueue, dir)
                    # Defer launching Git until the initial render has returned.
                    if devTimer < 0
                        devTimer = timer_start(0, (_) => {
                            devTimer = -1
                            PumpDevChecks()
                        })
                    endif
                endif
            endif
            width = max([width, strdisplaywidth(get(devinfo[dir], 'label', ''))])
        endif
    endfor
    return width
enddef

def PluginRow(lines: list<string>, marks: list<dict<any>>, row: dict<any>, nameWidth: number, timeWidth: number, devCol: number, branchWidth: number)
    var id = get(row, 'id', row.name)
    var icon = row.state ==# 'loaded' ? '● ' : (row.state =~# 'error\|restart' ? '! ' : '○ ')
    var dev = get(row, 'dev', '')
    var checked = has_key(marked, id) || (view ==# 'Plugins' && get(managedMarks, id, '') ==# get(row, 'section', row.state))
    add(lines, '    ')
    targets[string(len(lines))] = id
    Span(lines, marks, icon, row.state =~# 'error\|restart\|missing' ? 'Warn' : 'Teal')
    Span(lines, marks, checked ? '[x] ' : '    ', checked ? 'Header' : '')
    Span(lines, marks, row.name, 'Header')
    var col = strdisplaywidth(lines[-1]) + nameWidth - strdisplaywidth(row.name) + 3
    if !empty(row.loaded)
        lines[-1] ..= repeat(' ', col - strdisplaywidth(lines[-1]))
        Span(lines, marks, printf('%*.2f ms', timeWidth - 3, row.ms), 'Accent')
    endif
    if timeWidth > 0
        col += timeWidth + 3
    endif
    if !empty(row.reason)
        lines[-1] ..= repeat(' ', col - strdisplaywidth(lines[-1]))
        Span(lines, marks, row.reason, 'Muted')
    endif
    var git = get(devinfo, dev, {})
    if !empty(dev)
        lines[-1] ..= repeat(' ', max([3, devCol - strdisplaywidth(lines[-1])]))
        Span(lines, marks, 'dev', 'Teal')
        if !empty(git)
            lines[-1] ..= '   '
            if branchWidth > 0
                Span(lines, marks, git.label, '')
                lines[-1] ..= repeat(' ', branchWidth - strdisplaywidth(git.label) + 3)
            endif
            Span(lines, marks, git.changed ? 'modified' : 'clean', git.changed ? 'Warn' : 'Muted')
        endif
    endif
    if has_key(schemes, id)
        var current = get(g:, 'colors_name', '')
        if view !=# 'Plugins' || row.section !=# 'colorschemes'
            Span(lines, marks, '   colorscheme', 'Teal')
        endif
        if index(schemes[id], current) >= 0
            lines[-1] ..= '   '
            Span(lines, marks, ' current ', 'Active')
            Span(lines, marks, ' ' .. current, 'Header')
        endif
    endif
    if view ==# 'Plugins' && !has_key(row, 'id') && has_key(previews, id) && has_key(specs, id) && Ready(id)
        var commits = previews[id]
        if type(commits) != v:t_list
            Span(lines, marks, '   update check failed', 'Warn')
        else
            lines[-1] ..= '   '
            Span(lines, marks, 'updates available', 'Active')
            if empty(commits)
                Span(lines, marks, ' (commit history unavailable)', 'Muted')
            endif
            var preview: list<dict<string>> = []
            var ageCol = 0
            for commit in commits[: 4]
                var fields = split(commit, "\t", true)
                var subject = '  ' .. join(fields[2 :], ' ')
                ageCol = max([ageCol, strdisplaywidth(fields[0] .. subject) + 3])
                add(preview, {hash: fields[0], subject: subject, age: fields[1]})
            endfor
            for entry in preview
                add(lines, '          ')
                targets[string(len(lines))] = id
                Span(lines, marks, entry.hash, 'Accent')
                Span(lines, marks, entry.subject, 'Header')
                lines[-1] ..= repeat(' ', ageCol - strdisplaywidth(entry.hash .. entry.subject))
                Span(lines, marks, '(' .. entry.age .. ')', 'Muted')
            endfor
            if len(commits) > 5
                add(lines, '          ')
                targets[string(len(lines))] = id
                Span(lines, marks, '… more commits', 'Muted')
            endif
        endif
    endif
    if get(expanded, id, false)
        var spec = get(specs, row.name, {})
        var info = [['Source', get(spec, 'repo', get(get(active, row.name, {}), 'repo', ''))],
            ['State', row.state], ['Loaded', row.loaded], ['Locked', row.locked],
            ['Depends', join(get(spec, 'depends', []), ', ')]]
        if !empty(dev) && row.state ==# 'loaded'
            info = [['Source', spec.repo], ['State', row.state], ['Folder', dev],
                ['Branch', get(git, 'branch', '')], ['Locked', empty(row.locked) ? '' : row.locked[: 7] .. ' (inactive)'],
                ['Depends', join(spec.depends, ', ')]]
        elseif !empty(dev)
            insert(info, ['Folder', dev])
        elseif row.state ==# 'orphan'
            info = [['Path', row.path], ['Cleanup', 'Press x to uninstall all installed revisions']]
        elseif row.state ==# 'bundled'
            info = [['Path', row.path]]
        elseif has_key(row, 'path')
            info = [['Path', row.path], ['Migrate', empty(config) ? 'Space to select, m to review adoption' : 'Press m to review a manifest entry']]
        endif
        if has_key(schemes, id)
            add(info, ['Schemes', join(schemes[id], ', ')])
        endif
        for field in info
            if !empty(field[1])
                add(lines, '          ')
                targets[string(len(lines))] = id
                Span(lines, marks, printf('%-9s', field[0]), 'Muted')
                Span(lines, marks, field[1], 'Accent')
            endif
        endfor
    endif
enddef
def Refresh()
    var wins = panel > 0 ? win_findbuf(panel) : []
    if empty(wins) || painting
        return
    endif
    painting = true
    try
        var win = wins[0]
        var width = getwininfo(win)[0].width
        var oldline = getcurpos(win)[1]
        var selected = get(targets, string(oldline), '')
        var heading = get(headings, string(oldline), '')
        var headingLine = 0
        headings = {}
        var rows = ManagedStatus() + discovered
        var loaded = filter(copy(rows), (_, row) => !empty(row.loaded))
        var lines = ['  ']
        var marks: list<dict<any>> = []
        targets = {}
        sectionLines = {}
        sectionNames = {}
        for row in rows
            if has_key(row, 'id')
                continue
            endif
            # Section controls selection. Keep the real state for icons, details and actions.
            row.section = row.state
            if has_key(schemes, row.name) && index(['loaded', 'waiting'], row.state) >= 0
                row.section = 'colorschemes'
                if view ==# 'Plugins'
                    row.reason = row.state .. (row.reason ==# 'startup/config' ? '' : ' · ' .. row.reason)
                endif
            endif
            if has_key(managedMarks, row.name) && managedMarks[row.name] !=# row.section
                remove(managedMarks, row.name)
            endif
        endfor
        filter(managedMarks, (name, _) => has_key(specs, name))
        buttons = []
        var brandCol = strlen(lines[-1]) + 1
        Span(lines, marks, ' Packview ', 'Brand')
        add(buttons, {lnum: len(lines), col: brandCol, endcol: strlen(lines[-1]) + 1, action: 'Plugins'})
        for [label, key] in menu
            var caption = $' {label} '
            var shortcut = $'({key})'
            if strdisplaywidth(lines[-1] .. caption .. shortcut) + 3 > width
                add(lines, '  ')
            else
                lines[-1] ..= ' '
            endif
            var col = strlen(lines[-1]) + 1
            var tone = label ==# view ? 'Active' : 'Chip'
            Span(lines, marks, caption, tone)
            Span(lines, marks, shortcut, label ==# view ? 'ActiveKey' : 'Key')
            Span(lines, marks, ' ', tone)
            add(buttons, {lnum: len(lines), col: col, endcol: strlen(lines[-1]) + 1, action: label})
        endfor
        add(lines, '')
        add(lines, '  ')
        Span(lines, marks, printf('%d plugin%s', len(rows), len(rows) == 1 ? '' : 's'), 'Header')
        Span(lines, marks, $'   {len(loaded)} loaded by Packview', 'Muted')
        if pendingChecks > 0
            Span(lines, marks, '   checking for updates…', 'Muted')
        elseif !empty(checkInputs) && empty(previews)
            Span(lines, marks, '   All plugins up-to-date', 'Teal')
        endif
        if !empty(managerStatus)
            add(lines, '  ')
            if managerStatus.state ==# 'available'
                Span(lines, marks, ' Packview update available (S) ', 'Active')
                add(buttons, {lnum: len(lines), col: 3, endcol: strlen(lines[-1]) + 1, action: 'SelfUpdate'})
                Span(lines, marks, '  ' .. managerStatus.message, 'Header')
            else
                Span(lines, marks, managerStatus.message, managerStatus.state ==# 'error' ? 'Warn' : 'Teal')
            endif
        endif
        if !empty(operation)
            add(lines, '  ')
            Span(lines, marks, operation, operation =~? 'error' ? 'Warn' : 'Teal')
        endif
        if view ==# 'Help'
            add(lines, '')
            add(lines, '  ')
            Span(lines, marks, 'Keyboard', 'Header')
            for item in [['j / k', 'Move between headings and plugins'], ['Enter', 'Toggle group, plugin details or toolbar action'],
                    ['Click', 'Toggle group, select plugin or activate toolbar button'],
                    [empty(config) ? 'Space / m' : 'm', empty(config) ? 'Mark plugins / review adoption' : 'Review migration for selected plugin'], ['L / u', 'Load / update selected plugin'], ['I / U / R', 'Install missing plugins / apply available updates / restore locked revisions'],
                    ['S', 'Update Packview itself'], ['Space / A', 'Mark one managed plugin / all in its section'],
                    ['o', 'Open selected plugin on GitHub'], ['d', 'Disable / enable marked plugins or current row'],
                    ['x', 'Uninstall marked disabled plugins or current disabled / undeclared install'], ['C', 'Uninstall all undeclared Packview installs'],
                    ['E / e', 'Reload / edit configuration'], ['1 / P / ?', 'Plugins / load profile / help'], ['q / Esc', 'Close dashboard']]
                add(lines, '    ')
                Span(lines, marks, printf('%-12s', item[0]), 'Accent')
                Span(lines, marks, item[1], 'Header')
            endfor
        else
            var sections: list<list<string>> = [['Load errors', 'load error; restart'], ['Reload errors', 'reload error'],
                ['Restart required', 'restart required'],
                ['Missing', 'missing'], ['Loaded', 'loaded'], ['Waiting', 'waiting'],
                ['Colorschemes', 'colorschemes'], ['Disabled', 'disabled'],
                ['Discovered · undeclared Packview installs · x to uninstall', 'orphan'],
                [empty(config) ? 'Discovered · Space to select, m to adopt' : 'Discovered · m to migrate', 'discovered'],
                ['Bundled with Vim', 'bundled']]
            if view ==# 'Profile'
                sections = [['Load time · slowest first', 'profile']]
                sort(loaded, (a, b) => a.ms == b.ms ? 0 : (a.ms > b.ms ? -1 : 1))
            endif
            for [label, state] in sections
                var group = state ==# 'profile' ? loaded : filter(copy(rows), (_, row) => get(row, 'section', row.state) ==# state)
                if empty(group)
                    continue
                endif
                add(lines, '')
                add(lines, '  ')
                Span(lines, marks, label, 'Header')
                Span(lines, marks, $'  ({len(group)})', 'Muted')
                var header = len(lines)
                headings[string(header)] = state
                if state ==# heading
                    headingLine = header
                endif
                var hidden = get(collapsed, state, false)
                Span(lines, marks, hidden ? '  ▸' : '  ▾', 'Teal')
                if hidden
                    continue
                endif
                var selectable = index(['loaded', 'waiting', 'colorschemes', 'missing', 'disabled'], state) >= 0
                if selectable
                    sectionNames[state] = mapnew(group, (_, row) => row.name)
                    Span(lines, marks, ' · Space to select, A for all, ' .. (state ==# 'disabled' ? 'd to enable, x to uninstall' : 'd to disable'), 'Muted')
                endif
                var nameWidth = max(mapnew(group, (_, row) => strdisplaywidth(row.name)))
                var timeWidth = max(mapnew(group, (_, row) => empty(row.loaded) ? 0 : strlen(printf('%.2f ms', row.ms))))
                var branchWidth = DevBranchWidth(group)
                var reasonWidth = max(mapnew(group, (_, row) => empty(get(row, 'dev', '')) ? 0 : strdisplaywidth(row.reason)))
                var devCol = 10 + nameWidth + 3 + (timeWidth > 0 ? timeWidth + 3 : 0) + (reasonWidth > 0 ? reasonWidth + 3 : 0)
                # Keep the status visible when the branch only fits in details.
                if devCol + strlen('dev   ') + branchWidth + strlen('   modified') > width
                    branchWidth = 0
                endif
                for row in group
                    PluginRow(lines, marks, row, nameWidth, timeWidth, devCol, branchWidth)
                    if state ==# 'profile' && width >= 64 && loaded[0].ms > 0
                        var cells = max([1, float2nr(12 * row.ms / loaded[0].ms)])
                        add(lines, '          ')
                        targets[string(len(lines))] = row.name
                        Span(lines, marks, repeat('━', cells), 'Teal')
                    endif
                endfor
                if selectable
                    for lnum in range(header, len(lines))
                        sectionLines[string(lnum)] = state
                    endfor
                endif
            endfor
            if empty(rows) || (view ==# 'Profile' && empty(loaded))
                add(lines, '')
                add(lines, empty(rows) ? '  No plugins declared. Press e to edit your configuration.' : '  No Packview load timings yet.')
            endif
        endif
        setbufvar(panel, '&modifiable', 1)
        prop_clear(1, len(getbufline(panel, 1, '$')), {bufnr: panel})
        setbufline(panel, 1, lines)
        if len(getbufline(panel, 1, '$')) > len(lines)
            deletebufline(panel, len(lines) + 1, '$')
        endif
        for mark in marks
            prop_add(mark.line, mark.col, {bufnr: panel, type: mark.type, length: mark.length})
        endfor
        if headingLine > 0 && headingLine != oldline
            win_execute(win, $'call cursor({headingLine}, 3)')
        elseif !empty(selected) && get(targets, string(oldline), '') !=# selected
            for lnum in range(1, len(lines))
                if get(targets, string(lnum), '') ==# selected
                    win_execute(win, $'call cursor({lnum}, 5)')
                    break
                endif
            endfor
        endif
    finally
        setbufvar(panel, '&modifiable', 0)
        painting = false
    endtry
enddef

export def Redraw()
    if panel > 0 && bufloaded(panel)
        Palette()
        Refresh()
    endif
enddef
export def Dashboard()
    if !initialized
        Reload()
    endif
    RefreshDiscovery()
    ResetDevInfo()
    var wins = panel > 0 ? win_findbuf(panel) : []
    if !empty(wins)
        win_gotoid(wins[0])
    else
        tabnew
        panel = bufnr()
        view = 'Plugins'
        targets = {}
        expanded = {}
        collapsed = {}
        headings = {}
        marked = {}
        managedMarks = {}
        setlocal buftype=nofile bufhidden=wipe nobuflisted noswapfile wrap linebreak breakindent
        setlocal nonumber norelativenumber signcolumn=no foldcolumn=0 nolist nospell
        # Terminal scrolling clears newly exposed cells with the Normal background.
        setlocal nocursorcolumn nocursorline colorcolumn= wincolor=
        &l:statusline = '  Packview  %=%<Enter toggle group or details   ·   ? help   ·   q close  '
        &l:fillchars = 'eob: '
        file [Packview]
        Palette()
        nnoremap <silent><buffer> q <Cmd>call packview#Close()<CR>
        nnoremap <silent><buffer> <Esc> <Cmd>call packview#Close()<CR>
        nnoremap <silent><buffer> <CR> <Cmd>call packview#Activate()<CR>
        nnoremap <silent><buffer> <LeftMouse> <LeftMouse><Cmd>call packview#Activate(v:false)<CR>
        nnoremap <silent><buffer> j <Cmd>call packview#Move(1)<CR>
        nnoremap <silent><buffer> k <Cmd>call packview#Move(-1)<CR>
        nnoremap <silent><buffer> <Space> <Cmd>call packview#Row('mark')<CR>
        nnoremap <silent><buffer> A <Cmd>call packview#Row('markAll')<CR>
        nnoremap <silent><buffer> m <Cmd>call packview#Row('migrate')<CR>
        nnoremap <silent><buffer> o <Cmd>call packview#Row('open')<CR>
        nnoremap <silent><buffer> L <Cmd>call packview#Row('load')<CR>
        nnoremap <silent><buffer> d <Cmd>call packview#Row('toggle')<CR>
        nnoremap <silent><buffer> C <Cmd>call packview#Clean()<CR>
        nnoremap <silent><buffer> x <Cmd>call packview#Row('clean')<CR>
        nnoremap <silent><buffer> u <Cmd>call packview#Row('update')<CR>
        nnoremap <silent><buffer> e <Cmd>call packview#Edit()<CR>
        nnoremap <silent><buffer> E <Cmd>PackviewReload<CR>
        nnoremap <silent><buffer> I <Cmd>PackviewInstall<CR>
        nnoremap <silent><buffer> U <Cmd>PackviewUpdate<CR>
        nnoremap <silent><buffer> S <Cmd>PackviewSelfUpdate<CR>
        nnoremap <silent><buffer> R <Cmd>PackviewRestore<CR>
        nnoremap <silent><buffer> 1 <Cmd>call packview#Page('Plugins')<CR>
        nnoremap <silent><buffer> P <Cmd>call packview#Page('Profile')<CR>
        nnoremap <silent><buffer> ? <Cmd>call packview#Page('Help')<CR>
        augroup packview_dashboard
            autocmd!
            # Repaint the dashboard after Vim shifts previously drawn screen rows.
            execute 'autocmd WinScrolled ' .. win_getid() .. ' redraw!'
            autocmd VimResized,ColorScheme * call packview#Redraw()
        augroup END
    endif
    CheckUpdates(true)
    if get(g:, 'packview_check_self', true) && !empty(getftype(manager .. '/.git'))
            && index(['checking', 'updating', 'updated'], get(managerStatus, 'state', '')) < 0
        StartManagerJob(false)
    endif
    Refresh()
enddef

export def Close()
    if tabpagenr('$') == 1 && winnr('$') == 1
        enew
    else
        close
    endif
enddef

export def Edit()
    execute 'edit ' .. fnameescape(empty(config) ? vimrc_path : config)
enddef

export def Page(name: string)
    view = name
    Refresh()
    cursor(1, 3)
enddef

export def Move(step: number)
    var at = line('.')
    var current = get(targets, string(at), '')
    while at + step >= 1 && at + step <= line('$')
        at += step
        if has_key(headings, string(at))
            cursor(at, 3)
            return
        endif
        var name = get(targets, string(at), '')
        if !empty(name) && name !=# current
            while at > 1 && get(targets, string(at - 1), '') ==# name
                at -= 1
            endwhile
            cursor(at, 5)
            return
        endif
    endwhile
enddef

export def Activate(toggle_details: bool = true)
    for button in buttons
        if line('.') == button.lnum && col('.') >= button.col && col('.') < button.endcol
            if index(['Plugins', 'Profile', 'Help'], button.action) >= 0
                Page(button.action)
            elseif button.action ==# 'Clean'
                Clean()
            elseif button.action ==# 'Reload'
                Reload()
            elseif button.action ==# 'SelfUpdate'
                SelfUpdate('')
            else
                Run(tolower(button.action), [], '')
            endif
            return
        endif
    endfor
    var section = get(headings, string(line('.')), '')
    if !empty(section)
        collapsed[section] = !get(collapsed, section, false)
        Refresh()
    elseif toggle_details
        Row('details')
    endif
enddef

def OpenRepository(name: string)
    var source = ''
    if has_key(specs, name)
        source = specs[name].repo
    else
        for row in discovered
            if row.id ==# name
                source = get(row, 'repo', '')
                if empty(source)
                    source = row.state ==# 'orphan' ? row.packages[0] : row.path
                endif
                break
            endif
        endfor
    endif
    if !empty(source) && !empty(getftype(source .. '/.git'))
        try
            source = Git(['-C', source, 'config', '--get', 'remote.origin.url'])
        catch /^Git /
            source = ''
        endtry
    endif
    var slug = substitute(source, '\c^\%(https\?://\%(git::@\)\?github\.com/\|git@github\.com:\|ssh://git@github\.com/\|git://github\.com/\)', '', '')
    slug = substitute(slug, '/$', '', '')->substitute('\.git$', '', '')
    if slug =~# '^[A-Za-z0-9-]\+/[A-Za-z0-9_.-]\+$' && slug !~# '/\.\{1,2}$'
        dist#vim9#Open('https://github.com/' .. slug)
    else
        echo 'No GitHub repository found for this plugin'
    endif
enddef

export def Row(action: string)
    var name = get(targets, string(line('.')), '')
    var section = get(sectionLines, string(line('.')), '')
    var selection: list<string> = []
    if !empty(section)
        var group = sectionNames[section]
        selection = filter(copy(group), (_, n) => has_key(managedMarks, n))
        if action ==# 'markAll' || (action ==# 'mark' && empty(name))
            if len(selection) == len(group)
                filter(managedMarks, (_, state) => state !=# section)
            else
                for item in group
                    managedMarks[item] = section
                endfor
            endif
            Refresh()
            return
        elseif action ==# 'mark'
            if has_key(managedMarks, name)
                remove(managedMarks, name)
            else
                managedMarks[name] = section
            endif
            Refresh()
            return
        endif
        if empty(selection) && !empty(name)
            selection = [name]
        endif
        if !empty(selection) && action ==# 'clean' && section ==# 'disabled'
            Reload()
            Uninstall(DisabledInstalls(selection), selection)
            return
        endif
    endif
    if action ==# 'markAll'
        return
    endif
    if action ==# 'toggle' && (!empty(selection) || has_key(specs, name))
        if empty(selection)
            selection = [name]
        endif
        var enabling = !specs[selection[0]].enabled
        var guard = LockGuard()
        try
            ApplyConfig(selection)
            SyncColors(locks)
            filter(managedMarks, (n, _) => index(selection, n) < 0)
            operation = (enabling ? 'Re-enabled ' : 'Disabled ') .. join(selection, ', ')
            if !enabling && !empty(filter(copy(selection), (_, n) => has_key(active, n)))
                operation ..= ' (restart Vim to stop loaded plugins)'
            endif
        finally
            delete(guard, 'd')
        endtry
        Refresh()
        return
    endif
    if empty(name)
        return
    endif
    if action ==# 'open'
        OpenRepository(name)
        return
    endif
    if action ==# 'clean' && stridx(name, 'orphan/') != 0
        echo 'Select a disabled plugin or an undeclared Packview installation to uninstall'
        return
    endif
    if action ==# 'migrate' && empty(config) && !empty(marked)
        ReviewAdoption(filter(copy(discovered), (_, row) => has_key(marked, row.id)))
        return
    endif
    if action ==# 'mark' || action ==# 'migrate' || (action !=# 'details' && stridx(name, '/') >= 0)
        for row in discovered
            if row.id ==# name
                if row.state ==# 'orphan'
                    if action ==# 'clean'
                        Clean(row.id)
                    else
                        echo 'Press x to uninstall this undeclared plugin'
                    endif
                elseif row.state ==# 'bundled'
                    echo 'This package ships with Vim'
                elseif action ==# 'mark' && empty(config)
                    if has_key(marked, name)
                        remove(marked, name)
                    else
                        marked[name] = true
                    endif
                    Refresh()
                elseif action ==# 'migrate' && empty(config)
                    ReviewAdoption([row])
                elseif action ==# 'migrate'
                    Migrate(row)
                else
                    echo 'Use m to migrate this plugin to Packview first'
                endif
                return
            endif
        endfor
        echo 'Select a discovered plugin to migrate'
        return
    endif
    if action ==# 'load'
        Load(name, 'dashboard')
    elseif action ==# 'toggle'
        echo 'Select a declared plugin to toggle'
    elseif action ==# 'update'
        Run('update', [name], '')
    else
        expanded[name] = !get(expanded, name, false)
    endif
    Refresh()
enddef

def ImportEntry(row: dict<any>): dict<any>
    var entry = Discovery.Declaration(row, Git)
    var repo = Repo(entry.repo)
    if row.name !~# '^[A-Za-z0-9][A-Za-z0-9_.-]*$'
        throw 'Choose a valid installation name and add this plugin manually'
    endif
    if row.name ==# fnamemodify(repo, ':t')->substitute('\.git$', '', '')
        remove(entry, 'name')
    endif
    return entry
enddef

def Migrate(row: dict<any>)
    var entry = ImportEntry(row)
    var repo = Repo(entry.repo)
    # Edit the user's real buffer so pending edits and ordinary :write checks apply.
    var manifest = bufadd(config)
    bufload(manifest)
    var contents = join(getbufline(manifest, 1, '$'), "\n")
    var entries = contents =~# '^\_s*$' ? [] : json_decode(contents)
    if type(entries) != v:t_list
        throw 'Expected a JSON array in ' .. config
    endif
    for item in entries
        var existing = Repo(item.repo)
        var name = get(item, 'name', fnamemodify(existing, ':t')->substitute('\.git$', '', ''))
        if name ==? row.name || substitute(existing, '\.git$', '', '') ==# substitute(repo, '\.git$', '', '')
            throw 'Manifest already contains ' .. name
        endif
    endfor
    var prefix = empty(entries) ? '[' : substitute(contents, '\_s*]\_s*$', '', '') .. ','
    var lines = split(prefix, "\n", true) + ['  ' .. json_encode(entry), ']']
    execute 'sbuffer ' .. manifest
    setline(1, lines)
    if line('$') > len(lines)
        deletebufline(bufnr(), len(lines) + 1, '$')
    endif
    cursor(line('$') - 1, 1)
    echo 'Review and :write, retire the old declaration or package, restart Vim, then :PackviewInstall'
enddef

def DeclarationLiteral(entry: dict<any>): string
    var fields: list<string> = []
    for key in ['repo'] + sort(filter(keys(entry), (_, field) => field !=# 'repo'))
        var value = entry[key]
        var literal = type(value) == v:t_bool ? (value ? 'v:true' : 'v:false') : string(value)
        add(fields, string(key) .. ': ' .. literal)
    endfor
    return '{' .. join(fields, ', ') .. '}'
enddef

def ReviewAdoption(rows: list<dict<any>>)
    if empty(rows)
        throw 'Select a discovered plugin first'
    endif
    var entries: list<dict<any>> = []
    var revisions: dict<any> = {}
    var names = mapnew(keys(specs), (_, name) => tolower(name))
    var repos = mapnew(values(specs), (_, spec) => substitute(spec.repo, '\.git$', '', ''))
    var summary: list<string> = []
    for row in rows
        var entry = ImportEntry(row)
        var repo = Repo(entry.repo)
        var identity = substitute(repo, '\.git$', '', '')
        if index(names, tolower(row.name)) >= 0 || index(repos, identity) >= 0
            throw 'Duplicate declaration in selection or current configuration: ' .. row.name
        endif
        add(names, tolower(row.name))
        add(repos, identity)
        var sha: string
        if !empty(getftype(row.path .. '/.git'))
            var changes = split(Git(['-C', row.path, 'status', '--porcelain', '--untracked-files=all']), "\n")
            # :helptags commonly leaves a generated index in a clean package.
            if !empty(filter(changes, (_, change) => change !=# '?? doc/tags'))
                throw 'Review uncommitted files before capturing ' .. row.name
            endif
            sha = Git(['-C', row.path, 'rev-parse', '--verify', 'HEAD^{commit}'])
        else
            sha = input('Full commit SHA for ' .. row.name .. ' (or cancel): ')
        endif
        if !Revision(sha)
            throw 'Adoption needs the exact installed commit for ' .. row.name
        endif
        if has_key(entry, 'commit') && entry.commit !=? sha
            throw 'Declared pin differs from installed revision for ' .. row.name
        endif
        revisions[row.name] = {repo: repo, commit: tolower(sha)}
        add(entries, entry)
        add(summary, row.name .. '  ' .. sha)
    endfor
    var target = vimrc_path
    var manifest = bufadd(target)
    bufload(manifest)
    var current = getbufline(manifest, 1, '$')
    var vim9 = match(current, '^\s*vim9script\>') >= 0
    var extending = exists('g:packview_plugins') || match(current, 'g:packview_plugins') >= 0
    var assignment = (vim9 ? '' : 'let ') .. 'g:packview_plugins = '
    assignment ..= extending ? "get(g:, 'packview_plugins', []) + [" : "["
    var continuation = vim9 ? '    ' : '      \ '
    var block = [assignment] + mapnew(entries, (_, entry) => continuation .. DeclarationLiteral(entry) .. ',')
    add(block, (vim9 ? '' : '      \ ') .. ']')
    new
    setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
    b:packview_adoption = {target: target, block: block, revisions: revisions, lockfile: lockfile}
    setline(1, ['Review plugin adoption', '', target] + block + ['', lockfile] + summary
        + ['', 'a: record these revisions and add the block to your vimrc buffer', 'q: cancel'])
    setlocal nomodifiable nomodified
    nnoremap <silent><buffer> a <Cmd>call packview#AcceptAdoption()<CR>
    nnoremap <silent><buffer> q <Cmd>close<CR>
enddef

export def AcceptAdoption()
    var draft = get(b:, 'packview_adoption', {})
    if empty(draft) || !empty(config) || lockfile !=# draft.lockfile
        throw 'Open an adoption review for the current configuration first'
    endif
    var manifest = bufadd(draft.target)
    bufload(manifest)
    var text = getbufline(manifest, 1, '$')
    for line in draft.block[1 : -2]
        if index(text, line) >= 0
            throw 'This declaration is already in the vimrc buffer: ' .. line
        endif
    endfor
    if !getbufvar(manifest, '&modifiable') || getbufvar(manifest, '&readonly')
        throw 'The vimrc is read-only: ' .. draft.target
    endif
    var guard = LockGuard()
    try
        var updated = ReadLocks(lockfile)
        for [name, rev] in items(draft.revisions)
            if has_key(updated, name) && updated[name] !=# rev
                throw 'Existing lock differs for ' .. name .. '. Review ' .. lockfile
            endif
            updated[name] = rev
        endfor
        WriteLocks(updated)
    finally
        delete(guard, 'd')
    endtry
    var block = draft.block
    execute 'buffer ' .. manifest
    append(line('$'), [''] + block)
    cursor(line('$') - len(block) + 1, 1)
    marked = {}
    echo 'Revisions recorded. Save your vimrc, retire the old loaders, restart Vim, then :PackviewInstall'
enddef
