vim9script
if exists('g:loaded_packview')
    finish
endif
g:loaded_packview = true

command! Packview call packview#Dashboard()
command! PackviewReload call packview#Reload()
command! -bang PackviewInstall call packview#Run('install', [], <q-bang>)
command! -bang -nargs=* PackviewUpdate call packview#Run('update', [<f-args>], <q-bang>)
command! -bang PackviewRestore call packview#Run('restore', [], <q-bang>)
command! -nargs=1 PackviewLoad call packview#Load(<q-args>, 'manual')

augroup packview
    autocmd!
    autocmd FileType * call packview#OnFiletype(expand('<amatch>'))
augroup END

packview#Reload()
