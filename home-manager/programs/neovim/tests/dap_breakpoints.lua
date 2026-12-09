-- Run from the repository root with the installed plugins:
-- nvim --headless -u NONE -i NONE -l home-manager/programs/neovim/tests/dap_breakpoints.lua
vim.g.mapleader = ' '
for _, name in ipairs({ 'nvim-dap', 'nvim-dap-ui', 'nvim-nio', 'nvim-dap-virtual-text' }) do
  vim.opt.rtp:append(vim.fn.expand('~/.local/share/nvim/lazy/' .. name))
end
local root = vim.env.NVIM_CONFIG_ROOT or 'home-manager/programs/neovim/nvim'
dofile(root .. '/lua/plugins/dap.lua')[1].config()
local dap, dapui = require('dap'), require('dapui')
vim.api.nvim_buf_set_name(0, '/tmp/dap-ui-refresh.rs')
vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'let breakpoint_marker = 1;' })
local source_win = vim.api.nvim_get_current_win()
dapui.open()
vim.wait(50, function() return false end)
vim.api.nvim_set_current_win(source_win)
local windows = vim.api.nvim_list_wins()
local function contents()
  return table.concat(vim.api.nvim_buf_get_lines(dapui.elements.breakpoints.buffer(), 0, -1, false), '\n')
end
local function key(lhs)
  vim.fn.maparg(lhs, 'n', false, true).callback()
end
local function expect(predicate, message)
  assert(vim.wait(1000, function() return predicate(contents()) end), message .. ': ' .. contents())
  assert(vim.deep_equal(windows, vim.api.nvim_list_wins()), 'UI windows were recreated')
  assert(vim.api.nvim_get_current_win() == source_win, 'Source focus was lost')
end
assert(not dap.session(), 'This regression must run without an active debugger')
key(' db')
expect(function(text) return text:find('breakpoint_marker', 1, true) end, 'Added breakpoint missing')
key(' db')
expect(function(text) return text == '' end, 'Removed breakpoint still displayed')
key(' br')
expect(function(text) return text:find('breakpoint_marker', 1, true) end, 'Alias failed to refresh')
local original_input = vim.fn.input
vim.fn.input = function() return 'value == 42' end
key(' dB')
vim.fn.input = original_input
expect(function(text) return text:find('value == 42', 1, true) end, 'Condition missing')
key(' db')
expect(function(text) return text == '' end, 'Conditional breakpoint removal failed')
dapui.close()
local closed_windows = vim.api.nvim_list_wins()
key(' db')
vim.wait(50, function() return false end)
assert(vim.deep_equal(closed_windows, vim.api.nvim_list_wins()), 'Adding breakpoint reopened UI')
print('Breakpoint add/remove, alias and condition refresh passed without reopening the UI')
