execute 'source ' . fnameescape($PROFESSOR_SUITE . '/fixtures/declarations.vim')

function! Setup() abort
    let g:packview_check_self = v:false
    call DeclarePlugins(100)
    runtime plugin/packview.vim
endfunction

function! Benchmark() abort
    Packview
endfunction

function! Verify() abort
    call assert_equal('[Packview]', bufname())
    call assert_equal(100, len(filter(getline(1, "$"), {_, line -> line =~# 'tool[0-9]'})))
endfunction
