-- ⌘h/j/k/l move between splits, then on to the next saltty pane.
local bin = vim.env.SALTTY_BIN
-- A nested nvim would turn the outer one's keys off when it quits.
if not bin or vim.env.NVIM or vim.env.TMUX then return end

local function saltty(...)
  return vim.system({ bin .. "/saltty", ... })
end

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  vim.keymap.set({ "n", "i", "v", "t" }, "<D-" .. key .. ">", function()
    local from = vim.api.nvim_get_current_win()
    vim.cmd.wincmd(key)
    if vim.api.nvim_get_current_win() == from then saltty("focus", direction) end
  end, { desc = "Go " .. direction })
end

vim.api.nvim_create_autocmd({ "UIEnter", "VimResume" }, {
  callback = function() saltty("nav", "on") end,
})
vim.api.nvim_create_autocmd({ "VimLeavePre", "VimSuspend" }, {
  callback = function() saltty("nav", "off"):wait() end,
})
