vim9script

def PathKey(path: string): string
    var key = resolve(fnamemodify(path, ':p'))->substitute('\\', '/', 'g')->substitute('/$', '', '')
    return has('win32') ? tolower(key) : key
enddef

def External(name: string, path: string, source: string): dict<any>
    return {id: source .. '/' .. name .. '/' .. path, name: name, path: path, source: source,
        state: 'discovered', loaded: '', locked: '', ms: 0.0, reason: source}
enddef

export def Scan(root: string, manager: string): list<dict<any>>
    var rows: list<dict<any>> = []
    var seen = { [PathKey(manager)]: true }
    var plugs = get(g:, 'plugs', {})
    for name in get(g:, 'plugs_order', keys(plugs)->sort())
        if has_key(plugs, name)
            var row = External(name, plugs[name].dir, 'vim-plug')
            row.repo = get(plugs[name], 'uri', '')
            add(rows, row)
        endif
    endfor
    for bundle in get(g:, 'vundle#bundles', [])
        var row = External(bundle.name, bundle.rtpath, 'Vundle')
        row.repo = get(bundle, 'uri', '')
        add(rows, row)
    endfor
    for row in rows
        seen[PathKey(row.path)] = true
    endfor
    var managed = PathKey(root .. '/versions') .. '/'
    var dist = PathKey($VIMRUNTIME .. '/pack/dist')
    for kind in ['start', 'opt']
        for path in globpath(&packpath, 'pack/*/' .. kind .. '/*', true, true)
            var key = PathKey(path)
            if !isdirectory(path) || has_key(seen, key) || stridx(key, managed) == 0
                continue
            endif
            seen[key] = true
            var row = External(fnamemodify(path, ':t'), path, 'native ' .. kind)
            if PathKey(fnamemodify(path, ':h:h')) ==# dist
                row.state = 'bundled'
            endif
            add(rows, row)
        endfor
    endfor
    return rows
enddef

export def Declaration(row: dict<any>, Git: func(list<string>): string): dict<any>
    var options: dict<any> = {}
    var uri = ''
    var entry: dict<any> = {name: row.name}
    if row.source ==# 'vim-plug'
        options = get(get(g:, 'plugs', {}), row.name, {})
        uri = get(options, 'uri', '')
        for [old, newkey] in [['on', 'commands'], ['for', 'filetypes']]
            if has_key(options, old)
                var triggers = options[old]
                entry[newkey] = type(triggers) == v:t_string ? [triggers] : copy(triggers)
                entry.lazy = true
            endif
        endfor
    elseif row.source ==# 'Vundle'
        for bundle in get(g:, 'vundle#bundles', [])
            if bundle.name ==# row.name
                options = bundle
                uri = bundle.uri
                break
            endif
        endfor
    else
        if empty(getftype(row.path .. '/.git'))
            uri = input('Source repository for ' .. row.name .. ': ')
        else
            uri = Git(['-C', row.path, 'config', '--get', 'remote.origin.url'])
        endif
        if row.source ==# 'native opt'
            entry.lazy = true
        endif
    endif
    for key in ['tag', 'do', 'rtp', 'pinned', 'frozen']
        if !empty(get(options, key, 0))
            throw $'Review the {key} option and migrate this plugin manually'
        endif
    endfor
    for cmd in get(entry, 'commands', [])
        if cmd !~# '^[A-Z][A-Za-z0-9]*$'
            throw 'Only Ex command triggers can be imported from vim-plug'
        endif
    endfor
    for [old, newkey] in [['branch', 'branch'], ['commit', 'commit'], ['rev', 'commit']]
        if !empty(get(options, old, ''))
            entry[newkey] = options[old]
        endif
    endfor
    if has_key(entry, 'commit') && !packview#Revision(entry.commit)
        throw 'Use a full commit SHA to migrate this revision'
    endif
    if has_key(entry, 'branch') && (entry.branch !~# '^[A-Za-z0-9_][A-Za-z0-9_./-]*$' || has_key(entry, 'commit'))
        throw 'Review the branch and commit before migrating this plugin'
    endif
    if uri == ''
        throw 'Add this plugin manually using its source repository'
    endif
    entry.repo = substitute(uri, '^https://git::@github\.com/', 'https://github.com/', '')
    if entry.repo =~# '^https://[^/]*@'
        throw 'Use a repository URL without credentials in the manifest'
    endif
    return entry
enddef
