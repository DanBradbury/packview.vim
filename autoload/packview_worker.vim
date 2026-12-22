vim9script

# This clean child Vim only resolves Git data and writes checkouts and the lock.
# The interactive Vim sources plugins after the worker exits successfully.
try
    g:packview_worker = true
    g:packview_config = $PACKVIEW_CONFIG
    g:packview_root = $PACKVIEW_ROOT
    g:packview_lock = $PACKVIEW_LOCK
    &runtimepath = escape($PACKVIEW_MANAGER, ',') .. ',' .. &runtimepath
    if $PACKVIEW_MODE ==# 'check'
        packview#CheckWorker()
    elseif $PACKVIEW_MODE ==# 'self-check' || $PACKVIEW_MODE ==# 'self-update'
        var result = packview#ManagerRevision($PACKVIEW_MODE ==# 'self-update')
        writefile([json_encode(result)], $PACKVIEW_RESULT)
    else
        packview#Sync($PACKVIEW_MODE, json_decode($PACKVIEW_NAMES))
    endif
catch
    writefile([v:exception, v:throwpoint], $PACKVIEW_RESULT)
    cquit 1
endtry
qa!
