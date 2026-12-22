" Hold the number of dev rows constant across all operations.
let s:git_count = g:professor_params.git_checkouts
let s:operation = g:professor_params.operation

if index(['open', 'ready', 'repaint'], s:operation) < 0 || s:git_count < 0 || s:git_count > 5
    throw 'Invalid dev dashboard parameters'
endif

function! s:WaitForStatus() abort
    let start = reltime()
    while len(filter(getline(1, '$'), {_, line -> line =~# 'tool[0-9] .*dev .*main .*clean'})) < s:git_count
        if reltimefloat(reltime(start)) > 10
            throw 'Timed out waiting for dev checkout status'
        endif
        sleep 1m
    endwhile
endfunction

function! Setup() abort
    let g:packview_check_self = v:false
    let g:packview_plugins = []
    let g:packview_dev_path = $HOME . '/checkouts'
    for i in range(5)
        let name = 'tool' . i
        let dir = g:packview_dev_path . '/' . name
        call mkdir(dir, 'p')
        if i < s:git_count
            call system('git init -q -b main ' . shellescape(dir))
            if v:shell_error
                throw 'Cannot initialize ' . dir
            endif
        endif
        call add(g:packview_plugins, {'repo': 'fixture/' . name, 'dev': v:true, 'lazy': v:true})
    endfor
    runtime plugin/packview.vim
    if s:operation ==# 'repaint'
        let g:professor_iterations = 20
        Packview
        call s:WaitForStatus()
    endif
endfunction

function! Benchmark() abort
    if s:operation ==# 'repaint'
        call packview#Page('Plugins')
    else
        Packview
        if s:operation ==# 'ready'
            call s:WaitForStatus()
        endif
    endif
endfunction

function! Verify() abort
    call s:WaitForStatus()
    call assert_equal('[Packview]', bufname())
    let rows = filter(getline(1, '$'), {_, line -> line =~# 'tool[0-9] .*dev'})
    call assert_equal(5, len(rows))
    call assert_equal(s:git_count, len(filter(rows, {_, line -> line =~# 'dev .*main'})))
endfunction
