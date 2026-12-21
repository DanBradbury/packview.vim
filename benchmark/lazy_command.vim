function! Setup() abort
    let g:packview_dev_path = $HOME . '/checkouts'
    let dir = g:packview_dev_path . '/tool/plugin'
    call mkdir(dir, 'p')
    call writefile(['let g:fixture_loaded = 1', 'command! FixtureRun let g:fixture_called = 1'], dir . '/tool.vim')
    let g:packview_plugins = [{'repo': 'fixture/tool', 'dev': v:true, 'commands': ['FixtureRun']}]
    runtime plugin/packview.vim
    call assert_false(exists('g:fixture_loaded'))
endfunction

function! Benchmark() abort
    FixtureRun
endfunction

function! Verify() abort
    call assert_equal(1, g:fixture_called)
    call assert_equal('command FixtureRun', packview#Status()[0].reason)
endfunction
