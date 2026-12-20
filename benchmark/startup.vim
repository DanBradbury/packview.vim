execute 'source ' . fnameescape($PROFESSOR_SUITE . '/fixtures/declarations.vim')

function! Setup() abort
    call DeclarePlugins(g:professor_params.plugins)
endfunction

function! Benchmark() abort
    runtime plugin/packview.vim
endfunction

function! Verify() abort
    call assert_equal(2, exists(':Packview'))
    call assert_equal(g:professor_params.plugins, len(packview#Status()))
    if g:professor_params.plugins
        call assert_equal(2, exists(':Tool' . (g:professor_params.plugins - 1)))
    endif
endfunction
