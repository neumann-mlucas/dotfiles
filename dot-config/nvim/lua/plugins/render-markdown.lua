-- Render markdown in the buffer: headings, tables, code blocks, checkboxes, callouts.
-- Rendering hides in insert mode and on the cursor line, so editing stays raw.
local M = {
  "MeanderingProgrammer/render-markdown.nvim",
  dependencies = { "nvim-treesitter/nvim-treesitter", "nvim-mini/mini.icons" },
  ft = { "markdown" },
  opts = {
    heading = { sign = false, width = "block", right_pad = 1 }, -- no sign icon, no full-width bars
    code = { sign = false, width = "block", right_pad = 1 },
  },
  keys = {
    { "<leader>um", "<cmd>RenderMarkdown toggle<cr>", ft = "markdown", desc = "Toggle markdown render" },
  },
}
return M
