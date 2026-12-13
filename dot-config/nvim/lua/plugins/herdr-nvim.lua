-- Annotations for herdr-nvim: comment code here, then send the comments to an agent in Herdr.
-- The Herdr side (sidebar, file picker) is the herdr plugin chmarax.herdr-nvim.
-- The prefix is <leader>r because claudecode.nvim already uses <leader>a.
local M = {
  "ChmaraX/herdr-nvim",
  opts = { prefix = "<leader>r" },
}
return M
