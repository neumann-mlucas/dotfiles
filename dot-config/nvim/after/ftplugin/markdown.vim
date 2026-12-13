nnoremap <buffer> j gj
nnoremap <buffer> k gk
nnoremap <buffer> L g$
nnoremap <buffer> H g^
nnoremap <buffer> W w*#

" <leader>mp: preview with GitHub rendering in the browser; press again to stop.
" gh markdown-preview sends the file to GitHub's markdown API.
function! s:MarkdownPreview() abort
  if exists('g:md_preview_job') && jobwait([g:md_preview_job], 0)[0] == -1
    call jobstop(g:md_preview_job)
    unlet g:md_preview_job
    echo 'markdown preview stopped'
    return
  endif
  let g:md_preview_job = jobstart(['gh', 'markdown-preview', expand('%:p')])
  echo 'markdown preview: http://localhost:3333'
endfunction
nnoremap <buffer> <leader>mp <cmd>call <SID>MarkdownPreview()<CR>
