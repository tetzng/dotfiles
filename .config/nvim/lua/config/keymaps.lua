vim.keymap.set("n", "j", "v:count == 0 ? 'gj' : 'j'", { expr = true, silent = true })
vim.keymap.set("n", "k", "v:count == 0 ? 'gk' : 'k'", { expr = true, silent = true })
vim.keymap.set("n", "<C-p>", "<Cmd>SearchFiles<CR>", { desc = "Find files with preview" })
vim.keymap.set("n", "<leader>ff", "<Cmd>SearchGrep<CR>", { desc = "Search text with preview" })
vim.keymap.set("n", "<leader>e", "<Cmd>Explorer<CR>", { desc = "Toggle file explorer" })
vim.keymap.set("n", "<leader>E", "<Cmd>ExplorerReveal<CR>", { desc = "Reveal current file in explorer" })

vim.keymap.set("i", "<C-h>", "<BS>", { silent = true })
vim.keymap.set("i", "<C-a>", "<Home>", { silent = true })
vim.keymap.set("i", "<C-e>", "<End>", { silent = true })
vim.keymap.set("i", "<C-b>", "<Left>", { silent = true })
vim.keymap.set("i", "<C-f>", "<Right>", { silent = true })

vim.keymap.set("c", "<C-a>", "<Home>")
vim.keymap.set("c", "<C-e>", "<End>")
vim.keymap.set("c", "<C-b>", "<Left>")
vim.keymap.set("c", "<C-f>", "<Right>")

vim.keymap.set("t", "<C-q>", [[<C-\><C-n>]])
