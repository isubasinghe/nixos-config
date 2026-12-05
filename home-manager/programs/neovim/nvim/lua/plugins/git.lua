-- All Git leader mappings use <leader>g. LSP mappings use <leader>l.
local function review_branch()
  local root = vim.fs.root(0, '.git') or vim.fs.root(vim.fn.getcwd(), '.git')
  if not root then
    vim.notify('No Git repository for branch review', vim.log.levels.WARN)
    return
  end
  local result = vim.system({
    'git', '-C', root, 'for-each-ref', '--format=%(refname:short)', 'refs/heads', 'refs/remotes',
  }, { text = true }):wait()
  if result.code ~= 0 then
    vim.notify(result.stderr, vim.log.levels.ERROR)
    return
  end
  local branches = vim.split(result.stdout, '\n', { trimempty = true })
  if #branches == 0 then
    vim.notify('No branches available for review', vim.log.levels.WARN)
    return
  end
  vim.ui.select(branches, { prompt = 'Review HEAD against branch:' }, function(base)
    if base then
      require('diffview').open({ '-C=' .. root, base .. '...HEAD' })
    end
  end)
end

return {
  {
    "NeogitOrg/neogit",
    dependencies = {
      "nvim-lua/plenary.nvim",         -- required
    },
    config = true,
    keys = {
      { '<leader>gg', '<cmd>Neogit<cr>', desc = 'Open Git client' },
    },
  },
  {
    'tpope/vim-fugitive',
    keys = {
      { '<leader>ga', '<cmd>Git add -- %<cr>', desc = 'Stage current file (saved contents)' },
      { '<leader>gu', '<cmd>Git reset -- %<cr>', desc = 'Unstage current file (keep edits)' },
      { '<leader>gc', '<cmd>Git commit<cr>', desc = 'Commit staged changes' },
    },
  },
  {
    'lewis6991/gitsigns.nvim',
    opts = {
      on_attach = function(bufnr)
        local gs = require('gitsigns')
        local function map(mode, lhs, rhs, desc)
          vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, silent = true, desc = desc })
        end

        local function navigate(direction, motion)
          return function()
            if vim.wo.diff then
              vim.cmd.normal({ motion, bang = true })
            else
              gs.nav_hunk(direction)
            end
          end
        end

        map('n', ']c', navigate('next', ']c'), 'Next Git hunk')
        map('n', '[c', navigate('prev', '[c'), 'Previous Git hunk')
        map('n', '<leader>gs', gs.stage_hunk, 'Stage or unstage hunk')
        map('n', '<leader>gr', gs.reset_hunk, 'Reset hunk')
        map('x', '<leader>gs', function()
          gs.stage_hunk({ vim.fn.line('.'), vim.fn.line('v') })
        end, 'Stage or unstage selected lines')
        map('x', '<leader>gr', function()
          gs.reset_hunk({ vim.fn.line('.'), vim.fn.line('v') })
        end, 'Reset selected lines')
        map('n', '<leader>gp', gs.preview_hunk, 'Preview hunk')
        map('n', '<leader>gb', gs.blame_line, 'Blame current line')
        map('n', '<leader>gB', gs.blame, 'Blame buffer')
        map({ 'o', 'x' }, 'ih', gs.select_hunk, 'Select Git hunk')
      end,
    },
  },
  {
    'sindrets/diffview.nvim',
    dependencies = 'nvim-lua/plenary.nvim',
    keys = {
      { '<leader>gd', '<cmd>DiffviewOpen<cr>', desc = 'Review working changes' },
      { '<leader>gD', '<cmd>DiffviewOpen --cached<cr>', desc = 'Review staged changes' },
      { '<leader>gv', review_branch, desc = 'Review branch against base' },
      { '<leader>gq', '<cmd>DiffviewClose<cr>', desc = 'Close diff review' },
      { '<leader>gl', '<cmd>DiffviewFileHistory %<cr>', desc = 'Review current file history' },
    },
  },
}
