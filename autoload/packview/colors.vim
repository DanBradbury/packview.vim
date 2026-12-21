vim9script

# Vim searches opt packages for colors during vimrc processing, before it
# loads Packview. Use a different name so :packadd pv_NAME matches only the
# real checkout. Link the whole package for themes with relative imports.
const prefix = 'pv-color-'

def Publish(path: string, target: string)
    var tmp = fnamemodify(path, ':h') .. '/.pv-color-' .. getpid()
    if !empty(getftype(tmp))
        throw 'Inspect existing colorscheme link staging path: ' .. tmp
    endif
    var child = job_start(['ln', '-s', target, tmp], {in_io: 'null', out_io: 'null', err_io: 'null'})
    while job_status(child) ==# 'run'
        sleep 10m
    endwhile
    if job_status(child) ==# 'fail' || job_info(child).exitval != 0
        throw 'Cannot create colorscheme link: ' .. path
    endif
    if rename(tmp, path) != 0
        delete(tmp)
        throw 'Cannot publish colorscheme link: ' .. path
    endif
enddef

# Only replace or remove our own links, including dangling links left by
# cleanup. Other packages and links into another data root belong to the user.
export def Sync(dir: string, root: string, themes: dict<string>)
    if !isdirectory(dir)
        if empty(themes)
            return
        endif
        mkdir(dir, 'p')
    endif
    var versions = resolve(root) .. '/versions/'
    var pending = copy(themes)
    for file in readdir(dir, (f) => stridx(f, prefix) == 0)
        var name = strpart(file, len(prefix))
        var path = dir .. '/' .. file
        if getftype(path) !=# 'link' || name !~# '^[A-Za-z0-9][A-Za-z0-9_.-]*$'
            continue
        endif
        var old = resolve(path)
        var sha = fnamemodify(old, ':h:h:h:h:t')
        if !packview#Revision(sha) || old !=# versions .. name .. '/' .. sha .. '/pack/packview/opt/pv_' .. name
            continue
        endif
        if has_key(pending, name)
            var target = remove(pending, name)
            if old !=# resolve(target)
                Publish(path, target)
            endif
        elseif delete(path) != 0
            throw 'Cannot remove colorscheme link: ' .. path
        endif
    endfor
    for [name, target] in items(pending)
        var path = dir .. '/' .. prefix .. name
        if !empty(getftype(path))
            throw 'Colorscheme path already in use: ' .. path
        endif
        Publish(path, target)
    endfor
enddef
