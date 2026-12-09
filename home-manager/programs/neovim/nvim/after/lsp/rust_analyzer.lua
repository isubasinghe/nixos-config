-- Keep the handler in this tracked file so Git-based Nix flakes include it.
-- Bridge rust-analyzer's Debug CodeLens to the existing rust-gdb DAP adapter.
local function report(message)
  vim.notify(message, vim.log.levels.ERROR, { title = 'Rust debug' })
end

local function debug_runnable(runnable)
  if not runnable or runnable.kind ~= 'cargo' then
    report('Debug CodeLens requires a Cargo runnable.')
    return
  end

  local args = vim.deepcopy(runnable.args)
  -- JSON null becomes truthy vim.NIL, so normalize optional LSP fields before
  -- applying Lua defaults or passing them to vim.system and DAP.
  for key, value in pairs(args) do
    if value == vim.NIL then
      args[key] = nil
    end
  end
  local cargo_args = args.cargoArgs
  local subcommand = cargo_args[1]
  local is_test = subcommand == 'test' or subcommand == 'bench'
  if subcommand == 'run' then
    cargo_args[1] = 'build'
  elseif not is_test then
    report('Cannot debug Cargo command: ' .. tostring(subcommand))
    return
  end
  if vim.tbl_contains(cargo_args, '--doc') then
    report('Cargo doctests do not produce a standalone executable to debug.')
    return
  end
  if is_test and not vim.tbl_contains(cargo_args, '--no-run') then
    table.insert(cargo_args, '--no-run')
  end
  vim.list_extend(cargo_args, args.cargoExtraArgs or {})
  table.insert(cargo_args, '--message-format=json')
  local cmd = { args.overrideCargo or 'cargo' }
  vim.list_extend(cmd, cargo_args)
  local cwd = args.cwd or args.workspaceRoot or vim.fn.getcwd()

  vim.notify('Building ' .. runnable.label .. ' for debugging…')
  local ok, err = pcall(vim.system, cmd, {
    cwd = args.workspaceRoot or cwd,
    env = args.environment,
    text = true,
  }, vim.schedule_wrap(function(result)
    local executables, seen, diagnostics = {}, {}, {}
    for line in (result.stdout or ''):gmatch('[^\r\n]+') do
      local decoded, message = pcall(vim.json.decode, line)
      if decoded and type(message) == 'table' then
        if message.reason == 'compiler-message' and message.message.rendered then
          table.insert(diagnostics, message.message.rendered)
        elseif message.reason == 'compiler-artifact'
          and type(message.executable) == 'string'
          and not vim.tbl_contains(message.target.kind, 'custom-build')
          and (not is_test or message.profile.test)
          and not seen[message.executable]
        then
          seen[message.executable] = true
          table.insert(executables, message.executable)
        end
      end
    end
    if result.code ~= 0 then
      report('Cargo build failed:\n' .. table.concat(diagnostics, '\n') .. '\n' .. (result.stderr or ''))
      return
    end
    if #executables == 0 then
      report('Cargo did not produce an executable for ' .. runnable.label)
      return
    end

    local function launch(program)
      if not program then
        return
      end
      require('dap').run({
        name = runnable.label,
        type = 'rust',
        request = 'launch',
        program = program,
        cwd = cwd,
        args = args.executableArgs or {},
        env = args.environment and vim.tbl_extend('force', vim.fn.environ(), args.environment) or nil,
      })
    end
    if #executables == 1 then
      launch(executables[1])
    else
      vim.ui.select(executables, { prompt = 'Executable to debug:' }, launch)
    end
  end))
  if not ok then
    report('Could not start Cargo: ' .. tostring(err))
  end
end

-- rust-analyzer can panic on didSave while its VFS is still loading:
-- FileSourceRootInput is missing for a newly opened file. Replay saves once
-- serverStatus reports that workspace loading has finished.
return {
  commands = {
    ['rust-analyzer.debugSingle'] = function(command)
      debug_runnable(command.arguments[1])
    end,
  },
  settings = {
    ['rust-analyzer'] = {
      -- Keep CodeLens above attributes and doc comments, including #[inline].
      lens = { location = 'above_whole_item' },
    },
  },
  capabilities = { experimental = { serverStatusNotification = true } },
  on_init = function(client)
    local ready = false
    local pending = {}
    local notify = client.notify
    local status_handler = client.handlers['experimental/serverStatus']
      or vim.lsp.handlers['experimental/serverStatus']

    client.notify = function(self, method, params, bufnr)
      if method == 'textDocument/didSave' and not ready then
        pending[params.textDocument.uri] = { params = params, bufnr = bufnr }
        return true
      end
      if method == 'textDocument/didClose' then
        pending[params.textDocument.uri] = nil
      end
      return notify(self, method, params, bufnr)
    end

    client.handlers['experimental/serverStatus'] = function(err, result, ctx, config)
      if not err and result then
        ready = result.quiescent == true
        if ready then
          local saved = pending
          pending = {}
          for _, item in pairs(saved) do
            notify(client, 'textDocument/didSave', item.params, item.bufnr)
          end
        end
      end
      if status_handler then
        return status_handler(err, result, ctx, config)
      end
    end
  end,
}
