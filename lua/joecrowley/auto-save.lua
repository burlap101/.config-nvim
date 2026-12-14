local auto_save = require "auto-save"
local last_autosaved_buffer

local excluded_filetypes = {"gitrebase", "gitcommit", "oil"}

local function is_metabase_buffer(buf)
	local name = vim.api.nvim_buf_get_name(buf)
	return name:match("^metabase://") ~= nil
		or vim.b[buf].metabase_managed == true
		or vim.b[buf].metabase_question_id ~= nil
end

auto_save.setup({
	execution_message = {
		message = function()
			local bufnr = last_autosaved_buffer
			vim.schedule(function()
				if last_autosaved_buffer == bufnr then
					last_autosaved_buffer = nil
				end
			end)
			if bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].metabase_question_id then
				return "AutoSave: saving Metabase question"
			end
			return "AutoSave: saved at " .. vim.fn.strftime("%H:%M:%S")
		end,
	},
	condition = function(buf)
		local fn = vim.fn
		local utils = require("auto-save.utils.data")
		if is_metabase_buffer(buf) then
			return false
		end
		if
			fn.getbufvar(buf, "&modifiable") == 1 and
			utils.not_in(fn.getbufvar(buf, "&filetype"), excluded_filetypes) then
			last_autosaved_buffer = buf
			return true
		end
		return false
	end,
})
