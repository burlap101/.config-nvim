local M = {}

function M.grep_string()
	local root_output = vim.fn.system({ "git", "-C", vim.fn.getcwd(), "rev-parse", "--show-toplevel" })
	if vim.v.shell_error ~= 0 then
		vim.notify("Unable to determine Git repository root: " .. vim.trim(root_output), vim.log.levels.ERROR)
		return
	end

	local root = vim.trim(root_output)
	local files_output = vim.fn.system({ "git", "-C", root, "ls-files", "-z" })
	if vim.v.shell_error ~= 0 then
		vim.notify("Unable to list tracked Git files: " .. vim.trim(files_output), vim.log.levels.ERROR)
		return
	end

	-- Neovim represents NUL bytes in system output as SOH.
	local files = vim.split(files_output, "\1", { plain = true, trimempty = true })
	if #files == 0 then
		vim.notify("No tracked files found in the Git repository", vim.log.levels.WARN)
		return
	end

	require("telescope.builtin").grep_string({
		search = vim.fn.input("Grep for > "),
		cwd = root,
		search_dirs = files,
	})
end

return M
