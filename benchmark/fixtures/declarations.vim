" Give every entry a lazy command and a filetype that the miss case won't match.
function! DeclarePlugins(count) abort
    let g:packview_plugins = []
    for i in range(a:count)
        call add(g:packview_plugins, {'repo': 'fixture/tool' . i,
                    \ 'commands': ['Tool' . i], 'filetypes': ['fixture' . i]})
    endfor
endfunction
