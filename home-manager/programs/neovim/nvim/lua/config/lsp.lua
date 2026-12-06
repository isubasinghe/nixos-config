-- Shared LSP setup: the on_attach function and the client capabilities.
-- Used by lua/plugins/lsp.lua for all servers, and for metals.
local M = {}

function M.on_attach(client, bufnr)
  vim.bo[bufnr].omnifunc = 'v:lua.vim.lsp.omnifunc'

  local function lsp_map(lhs, rhs, desc)
    vim.keymap.set('n', lhs, rhs, {
      buffer = bufnr,
      noremap = true,
      silent = true,
      desc = desc,
    })
  end

  lsp_map('gD', vim.lsp.buf.declaration, 'Go to declaration')
  lsp_map('gd', vim.lsp.buf.definition, 'Go to definition')
  lsp_map('K', vim.lsp.buf.hover, 'Show hover documentation')
  lsp_map('<C-space>', vim.lsp.buf.hover, 'Show hover documentation')
  lsp_map('gi', vim.lsp.buf.implementation, 'Go to implementation')
  lsp_map('<C-k>', vim.lsp.buf.signature_help, 'Show signature help')
  -- Keep conventional motions above. Group leader actions under LSP.
  lsp_map('gr', vim.lsp.buf.references, 'List references')
  lsp_map('<leader>ld', vim.lsp.buf.definition, 'Go to definition')
  lsp_map('<leader>lD', vim.lsp.buf.declaration, 'Go to declaration')
  lsp_map('<leader>lr', vim.lsp.buf.references, 'List references')
  lsp_map('<leader>li', vim.lsp.buf.implementation, 'Go to implementation')
  lsp_map('<leader>lk', vim.lsp.buf.hover, 'Show hover documentation')
  lsp_map('<leader>ls', vim.lsp.buf.signature_help, 'Show signature help')
  lsp_map('<leader>lwa', vim.lsp.buf.add_workspace_folder, 'Add workspace folder')
  lsp_map('<leader>lwr', vim.lsp.buf.remove_workspace_folder, 'Remove workspace folder')
  lsp_map('<leader>lwl', function()
    print(vim.inspect(vim.lsp.buf.list_workspace_folders()))
  end, 'List workspace folders')
  lsp_map('<leader>lt', vim.lsp.buf.type_definition, 'Go to type definition')
  lsp_map('<leader>ln', vim.lsp.buf.rename, 'Rename symbol')
  lsp_map('<leader>la', vim.lsp.buf.code_action, 'Code action')
  if client.name == 'rust_analyzer' and client:supports_method('textDocument/codeLens') then
    -- rust-analyzer exposes individual test runs as CodeLens actions.
    vim.lsp.codelens.enable(true, { bufnr = bufnr })
    lsp_map('<leader>ll', vim.lsp.codelens.run, 'Run code lens (Rust test)')
  end
  lsp_map('<leader>le', vim.diagnostic.open_float, 'Show line diagnostics')
  lsp_map('[d', vim.diagnostic.goto_prev, 'Previous diagnostic')
  lsp_map(']d', vim.diagnostic.goto_next, 'Next diagnostic')
  lsp_map('<leader>lq', vim.diagnostic.setloclist, 'Diagnostics to location list')
  lsp_map('<leader>lS', function()
    require('telescope.builtin').lsp_document_symbols()
  end, 'Search document symbols')
  lsp_map('<leader>lW', function()
    require('telescope.builtin').lsp_dynamic_workspace_symbols()
  end, 'Search workspace symbols')
  lsp_map('<leader>lci', function()
    require('telescope.builtin').lsp_incoming_calls()
  end, 'Find incoming calls')
  local function format()
    vim.lsp.buf.format({ async = true })
  end
  lsp_map('<leader>lf', format, 'Format buffer')
  vim.api.nvim_buf_create_user_command(bufnr, 'Format', format, { desc = 'Format current buffer with LSP' })
end

function M.capabilities()
  local capabilities = vim.lsp.protocol.make_client_capabilities()
  return require('cmp_nvim_lsp').default_capabilities(capabilities)
end

return M
