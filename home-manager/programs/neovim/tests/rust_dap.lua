-- Run from the repository root:
-- nvim --headless -u NONE -i NONE -l home-manager/programs/neovim/tests/rust_dap.lua
local root = vim.env.NVIM_CONFIG_ROOT or vim.fn.getcwd() .. '/home-manager/programs/neovim/nvim'
-- Load only the tracked LSP file: no repository Lua helper can mask a missing
-- module in the Git-based Nix flake's installed configuration.
local config = dofile(root .. '/after/lsp/rust_analyzer.lua')
local handler = assert(config.commands['rust-analyzer.debugSingle'])
local built, launched, messages, selected
local output, spawn_error
local real_system = vim.system
vim.notify = function(message)
  table.insert(messages, message)
end
package.loaded.dap = { run = function(options) launched = options end }
vim.system = function(cmd, opts, callback)
  if spawn_error then error(spawn_error) end
  built = { cmd = cmd, opts = opts }
  callback(output)
end
vim.ui.select = function(items, _, callback)
  selected = items
  callback(items[2])
end

local function artifact(path, test, kind)
  return vim.json.encode({
    reason = 'compiler-artifact', executable = path,
    profile = { test = test }, target = { kind = { kind or 'bin' } },
  })
end
local function run(cargo_args, stdout, code, extra)
  built, launched, selected, messages = nil, nil, nil, {}
  output = { code = code or 0, stdout = stdout or '', stderr = 'cargo stderr' }
  local runnable = {
    kind = 'cargo', label = 'test tests::selected',
    args = vim.tbl_extend('force', {
      cargoArgs = cargo_args, executableArgs = { 'tests::selected', '--exact' },
      cwd = '/workspace/member', workspaceRoot = '/workspace',
      environment = { RUST_BACKTRACE = '1' },
    }, extra or {}),
  }
  handler({ arguments = { runnable } })
  vim.wait(50, function() return launched ~= nil or #messages > 1 end)
  return runnable
end

local runnable = run({ 'test', '--package', 'demo', '--lib' }, table.concat({
  artifact('/tmp/build-script', false, 'custom-build'),
  artifact(vim.NIL, false, 'lib'),
  artifact('/tmp/test-binary', true, 'lib'),
  artifact('/tmp/test-binary', true, 'lib'),
}, '\n'))
assert(vim.deep_equal(built.cmd, {
  'cargo', 'test', '--package', 'demo', '--lib', '--no-run', '--message-format=json',
}))
assert(built.opts.cwd == '/workspace')
assert(built.opts.env.RUST_BACKTRACE == '1')
assert(launched.program == '/tmp/test-binary' and not selected)
assert(launched.type == 'rust' and launched.request == 'launch')
assert(launched.cwd == '/workspace/member')
assert(vim.deep_equal(launched.args, { 'tests::selected', '--exact' }))
assert(launched.env.RUST_BACKTRACE == '1' and launched.env.PATH == vim.env.PATH)
assert(vim.deep_equal(runnable.args.cargoArgs, { 'test', '--package', 'demo', '--lib' }))

run({ 'run', '--bin', 'demo' }, artifact('/tmp/demo', false), 0, {
  overrideCargo = '/custom/cargo', cargoExtraArgs = { '--offline' },
})
assert(vim.deep_equal(built.cmd, {
  '/custom/cargo', 'build', '--bin', 'demo', '--offline', '--message-format=json',
}))
assert(launched.program == '/tmp/demo')

local null_args = vim.json.decode([[{
  "overrideCargo": null, "cwd": null, "workspaceRoot": null,
  "environment": null, "cargoExtraArgs": null, "executableArgs": null
}]])
local null_runnable = run({ 'run' }, artifact('/tmp/demo', false), 0, null_args)
assert(built.cmd[1] == 'cargo')
assert(built.opts.cwd == vim.fn.getcwd() and built.opts.env == nil)
assert(launched.cwd == vim.fn.getcwd() and launched.env == nil)
assert(vim.deep_equal(launched.args, {}))
assert(null_runnable.args.overrideCargo == vim.NIL, 'LSP payload was mutated')

run({ 'test' }, artifact('/tmp/one', true) .. '\n' .. artifact('/tmp/two', true))
assert(#selected == 2 and launched.program == '/tmp/two')

run({ 'test' }, vim.json.encode({
  reason = 'compiler-message', message = { rendered = 'type mismatch' },
}), 1)
assert(not launched and messages[2]:find('type mismatch') and messages[2]:find('cargo stderr'))
run({ 'test' }, artifact(vim.NIL, false, 'lib'))
assert(not launched and messages[2]:find('did not produce an executable'))
run({ 'test', '--doc' })
assert(not built and not launched and messages[1]:find('doctests'))
spawn_error = 'ENOENT'
run({ 'test' })
assert(not launched and messages[2]:find('Could not start Cargo'))
spawn_error = nil

-- Exercise the async build and artifact parsing with a real, dependency-free crate.
vim.system = real_system
local fixture = vim.fn.tempname()
vim.fn.mkdir(fixture .. '/src', 'p')
vim.fn.writefile({
  '[package]', 'name = "dap-code-lens-check"', 'version = "0.1.0"', 'edition = "2021"',
}, fixture .. '/Cargo.toml')
vim.fn.writefile({
  'fn main() { println!("debug binary"); }',
  '#[test]', 'fn selected() { assert_eq!(2 + 2, 4); }',
  '#[test]', 'fn unselected() { panic!("must not run"); }',
}, fixture .. '/src/main.rs')
for _, subcommand in ipairs({ 'test', 'run' }) do
  launched, messages = nil, {}
  -- Exercise the decoded LSP payload, including an explicit JSON null override.
  handler(vim.json.decode(vim.json.encode({ arguments = { {
    kind = 'cargo', label = 'debug ' .. subcommand,
    args = {
      cargoArgs = { subcommand, '--offline' }, cwd = fixture, workspaceRoot = vim.NIL,
      overrideCargo = vim.NIL, environment = vim.NIL, cargoExtraArgs = vim.NIL,
      executableArgs = subcommand == 'test' and { 'selected', '--exact' } or {},
    },
  } } })))
  assert(vim.wait(30000, function() return launched ~= nil or #messages > 1 end), 'build timed out')
  assert(launched, vim.inspect(messages))
  assert(vim.fn.executable(launched.program) == 1)
  local cmd = { launched.program }
  vim.list_extend(cmd, launched.args)
  local result = real_system(cmd, { cwd = fixture, text = true }):wait()
  assert(result.code == 0, result.stderr)
  if subcommand == 'test' then
    assert(result.stdout:find('1 passed') and result.stdout:find('1 filtered out'), result.stdout)
  else
    assert(result.stdout:find('debug binary'), result.stdout)
  end
end
vim.fn.delete(fixture, 'rf')
print('Rust Debug CodeLens: regression checks and real Cargo test/binary builds passed')
