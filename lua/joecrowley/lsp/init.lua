require("mason").setup()
require("mason-lspconfig").setup({
	-- kotlin.nvim starts kotlin-lsp itself (with the handlers/inlay hints it needs)
	automatic_enable = { exclude = { "kotlin_lsp" } },
})
require("joecrowley.lsp.configs")
require("joecrowley.lsp.config")
