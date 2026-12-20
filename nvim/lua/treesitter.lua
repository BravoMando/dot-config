-- nvim/lua/treesitter.lua
-- Highlighting, folding and indentation all run through Neovim's own
-- vim.treesitter API. nvim-treesitter is kept only as a parser *installer*:
-- Neovim core ships c/lua/markdown parsers and queries, but nothing provides
-- cpp or cmake, and no distro package does either.
local M = {}
local ts = require("nvim-treesitter")

-- filetypes to start the native highlighter on
local filetypes = { c = true, cpp = true, lua = true, cmake = true, markdown = true }
-- languages that need a parser on disk (markdown pulls in markdown_inline)
local parsers = { "c", "cpp", "lua", "cmake", "markdown", "markdown_inline" }

-- Resolved the same way Neovim does: any parser/*.so on the runtimepath counts,
-- so the ones shipped in /usr/share/nvim/runtime satisfy c, lua and markdown.
local function have_parser(lang)
  return vim.api.nvim_get_runtime_file("parser/" .. lang .. ".so", false) ~= ""
end

local function missing_parsers()
  local out = {}
  for _, lang in ipairs(parsers) do
    if not have_parser(lang) then out[#out + 1] = lang end
  end
  return out
end

local group = vim.api.nvim_create_augroup("UserTreesitter", { clear = true })

local function start(buf)
  local filetype = vim.bo[buf].filetype
  if not filetypes[filetype] then return end
  if not have_parser(filetype) then return end
  if pcall(vim.treesitter.start, buf) then
    -- Treesitter folds only work when the expression folds are taken from it.
    -- Scoped to these filetypes: foldmethod=expr is slow on buffers that have
    -- no parser behind it.
    vim.opt_local.foldmethod = "expr"
    vim.opt_local.foldexpr = "v:lua.vim.treesitter.foldexpr()"
  end
end

function M.install()
  local need = missing_parsers()
  -- Without this guard every startup re-ran the installer for all six parsers.
  if #need == 0 then return end
  if vim.fn.executable("tree-sitter") ~= 1 then
    vim.notify("tree-sitter CLI missing; run :DevToolsInstall", vim.log.levels.WARN)
    return
  end
  local compiler = false
  for _, name in ipairs({ "cc", "gcc", "clang", "cl" }) do
    compiler = compiler or vim.fn.executable(name) == 1
  end
  if not compiler then
    vim.notify("A C compiler is required to build Tree-sitter parsers", vim.log.levels.WARN)
    return
  end
  ts.install(need):await(function(err)
    vim.schedule(function()
      if err then
        vim.notify("Parser install failed: " .. tostring(err), vim.log.levels.ERROR)
        return
      end
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then start(buf) end
      end
    end)
  end)
end

vim.api.nvim_create_autocmd({ "FileType", "BufEnter" }, {
  group = group,
  callback = function(ev) start(ev.buf) end,
})
-- First run only: mason reports the CLI ready, then the parsers get built.
vim.api.nvim_create_autocmd("User", {
  group = group,
  pattern = "DevToolReady",
  callback = function(ev)
    if ev.data.package == "tree-sitter-cli" then M.install() end
  end,
})
vim.api.nvim_create_user_command("DevParsersInstall", M.install, {})
return M
