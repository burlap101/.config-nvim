vim.opt.exrc = true
vim.opt.errorbells = false
vim.opt.shiftwidth = 4
vim.opt.expandtab = true
vim.opt.smartindent = true
vim.opt.nu = true
vim.opt.relativenumber = true
vim.opt.hidden = true
vim.opt.wrap = false
vim.opt.smartcase = true
vim.opt.ignorecase = true
vim.opt.swapfile = false
vim.opt.backup = false
vim.opt.undofile = true
vim.opt.incsearch = true
vim.opt.signcolumn = "yes"
vim.opt.list = true
vim.opt.listchars = {
	tab = "| ",
	multispace = "|   "
}
vim.opt.scrolloff = 8
vim.opt.hlsearch = false
vim.opt.number = true
vim.opt.termguicolors = true
vim.opt.wildignore = vim.opt.wildignore + { "*.pyc", "node_modules" }
vim.opt.updatetime = 50
vim.opt.cmdheight = 1

vim.opt.colorcolumn = "120"

vim.g.mapleader = " "

local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
local lazyentrypoint = lazypath .. "/lua/lazy/init.lua"
if not vim.uv.fs_stat(lazyentrypoint) then
	if vim.uv.fs_stat(lazypath) then
		error(("Found an incomplete lazy.nvim installation at %s"):format(lazypath))
	end
	vim.fn.mkdir(vim.fn.fnamemodify(lazypath, ":h"), "p")
	local output = vim.fn.system({
		"git",
		"clone",
		"--filter=blob:none",
		"--depth=1",
		"--single-branch",
		"--branch=stable", -- latest stable release
		-- Bypass the global HTTPS-to-SSH rewrite for public GitHub clones.
        -- This exists due to Synergy .ssh/config rewrites.
		"https://github.com:443/folke/lazy.nvim.git",
		lazypath,
	})
	if vim.v.shell_error ~= 0 then
		error(("Failed to install lazy.nvim: %s"):format(output))
	end
	if not vim.uv.fs_stat(lazyentrypoint) then
		error(("lazy.nvim clone completed without creating %s"):format(lazyentrypoint))
	end
end
vim.opt.rtp:prepend(lazypath)

require('joecrowley')
