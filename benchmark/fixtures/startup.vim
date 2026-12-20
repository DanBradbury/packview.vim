execute 'source ' . fnameescape($PROFESSOR_SUITE . '/fixtures/declarations.vim')

function! Setup() abort
    call DeclarePlugins(g:fixture_size)
endfunction

function! Benchmark() abort
    runtime plugin/packview.vim
endfunction

function! Verify() abort
    call assert_equal(2, exists(':Packview'))
    call assert_equal(g:fixture_size, len(packview#Status()))
    if g:fixture_size
        call assert_equal(2, exists(':Tool' . (g:fixture_size - 1)))
    endif
endfunction
