-- nvim/lua/editing.lua
require("mini.statusline").setup()
require("mini.pairs").setup()
require("mini.surround").setup()
require("mini.ai").setup()
require("mini.diff").setup()
-- project.lua/lsp.lua/mason-tools.lua report through vim.notify constantly; the
-- default echo turns each one into a "Hit ENTER" prompt that interrupts a build.
require("mini.notify").setup({ window = { winblend = 5 } })
require("mini.cursorword").setup()
require("mini.clue").setup({
  triggers = {
    { mode = "n", keys = "<leader>" },
    { mode = "x", keys = "<leader>" },
    { mode = "n", keys = "g" },
    { mode = "n", keys = "[" },
    { mode = "n", keys = "]" },
  },
  clues = {
    require("mini.clue").gen_clues.g(),
    { mode = "n", keys = "<leader>c", desc = "+Code" },
    { mode = "n", keys = "<leader>d", desc = "+Debug" },
    { mode = "n", keys = "<leader>f", desc = "+Find" },
    { mode = "n", keys = "<leader>p", desc = "+Project" },
  },
  window = { delay = 300 },
})
