execute 'source ' . fnameescape($PROFESSOR_SUITE . '/fixtures/declarations.vim')
let g:professor_iterations = 200

function! Setup() abort
    call DeclarePlugins(100)
    runtime plugin/packview.vim
endfunction

function! Benchmark() abort
    doautocmd <nomodeline> FileType text
endfunction

function! Verify() abort
    call assert_true(exists('#packview#FileType'))
    call assert_equal(100, len(filter(packview#Status(), 'v:val.state ==# "missing"')))
endfunction
