-- nvim/lua/completion.lua
vim.opt.completeopt = 'menuone,noselect,popup,fuzzy'

-- clangd already advertises . < > : " / * . These are the C++ positions where a
-- menu is genuinely wanted but a server often stays quiet.
--
-- Deliberately no letters or digits: with autotrigger enabled every alphanumeric
-- keystroke becomes a round trip to clangd, including inside comments and string
-- literals, and that is where typing lag on large translation units comes from.
-- Once the menu is open, typing filters it locally, and vim.lsp.completion
-- re-requests on its own while clangd keeps the list marked incomplete.
-- <C-Space> covers the on-demand case.
local extra_triggers = { "(", "[", "{", "=", ",", "&", "|", "+", "-", "*", "/", "%", "!", "?", ":", "<", ">", ".", "#" }

local function add_triggers(client)
  local provider = client.server_capabilities.completionProvider
  if not provider then
    return
  end
  provider.triggerCharacters = provider.triggerCharacters or {}
  local seen = {}
  for _, char in ipairs(provider.triggerCharacters) do
    seen[char] = true
  end
  for _, char in ipairs(extra_triggers) do
    if not seen[char] then
      table.insert(provider.triggerCharacters, char)
      seen[char] = true
    end
  end
end

local function set_keymaps(buf)
  vim.keymap.set({ 'i', 's' }, '<Tab>', function()
    if vim.fn.pumvisible() == 1 then
      return '<C-n>'
    elseif vim.snippet.active({ direction = 1 }) then
      return '<Cmd>lua vim.snippet.jump(1)<CR>'
    end
    return '<Tab>'
  end, { buffer = buf, expr = true, silent = true, desc = 'LSP: Next item / snippet jump' })

  vim.keymap.set({ 'i', 's' }, '<S-Tab>', function()
    if vim.fn.pumvisible() == 1 then
      return '<C-p>'
    elseif vim.snippet.active({ direction = -1 }) then
      return '<Cmd>lua vim.snippet.jump(-1)<CR>'
    end
    return '<S-Tab>'
  end, { buffer = buf, expr = true, silent = true, desc = 'LSP: Previous item / snippet jump' })

  vim.keymap.set('i', '<CR>', function()
    if vim.fn.pumvisible() == 1 then
      if vim.fn.complete_info({ 'selected' }).selected == -1 then
        return '<C-n><C-y>'
      end
      return '<C-y>'
    end
    -- This buffer-local mapping shadows mini.pairs' global <CR>. Returning a
    -- plain '<CR>' from an expr+noremap mapping does not re-trigger it, which
    -- silently killed "{ + <CR>" pair splitting in every LSP buffer. Hand the
    -- key to mini.pairs instead so it still splits and indents.
    return require('mini.pairs').cr()
  end, { buffer = buf, expr = true, silent = true, desc = 'LSP: Accept completion / newline' })

  vim.keymap.set('i', '<Esc>', function()
    if vim.fn.pumvisible() == 1 then
      return '<C-e>'
    end
    return '<Esc>'
  end, { buffer = buf, expr = true, silent = true, desc = 'LSP: Close menu / normal Esc' })

  -- Core binds no manual trigger, so autotrigger is otherwise the only way in:
  -- after dismissing the menu with <Esc> there was no way back without retyping.
  vim.keymap.set('i', '<C-Space>', vim.lsp.completion.get, { buffer = buf, desc = 'LSP: Trigger completion' })
end

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('UserCompletion', {}),
  callback = function(args)
    local clients = vim.lsp.get_clients({ bufnr = args.buf, method = 'textDocument/completion' })
    for _, client in ipairs(clients) do
      add_triggers(client)
      vim.lsp.completion.enable(true, client.id, args.buf, { autotrigger = true })
    end
    if #clients > 0 then
      set_keymaps(args.buf)
    end
  end,
})
