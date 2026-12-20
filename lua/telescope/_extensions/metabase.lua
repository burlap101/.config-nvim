local actions = require("telescope.actions")
local action_state = require("telescope.actions.state")
local conf = require("telescope.config").values
local finders = require("telescope.finders")
local metabase = require("joecrowley.metabase")
local metabase_oil = require("joecrowley.metabase_oil")
local pickers = require("telescope.pickers")
local previewers = require("telescope.previewers")

local M = {}

local ITEM_TYPES = {
	card = { icon = "󰘥", label = "question" },
	collection = { icon = "󰉋", label = "collection" },
	dashboard = { icon = "󰕮", label = "dashboard" },
}

local function item_type(entry)
	local model = entry.meta.metabase_model
	return ITEM_TYPES[model] or { icon = "󰈙", label = model }
end

local function display_name(entry)
	local kind = item_type(entry)
	return string.format("%s %s [%s] [%s]", kind.icon, entry.path, kind.label, entry.meta.metabase_id)
end

local function collect_items(callback)
	local entries = {}
	local visited = {}
	local pending = { { id = "root", path = "" } }

	local function fetch_next()
		local collection = table.remove(pending)
		if not collection then
			table.sort(entries, function(left, right)
				return display_name(left) < display_name(right)
			end)
			callback(nil, entries)
			return
		end
		local collection_id = collection.id
		if visited[collection_id] then
			fetch_next()
			return
		end
		visited[collection_id] = true

		metabase_oil.list_collection(collection_id, function(err, collection_entries)
			if err then
				callback(err)
				return
			end
			for _, entry in ipairs(collection_entries) do
				entry.path = collection.path == "" and entry.name or collection.path .. "/" .. entry.name
				table.insert(entries, entry)
				if entry.meta.metabase_model == "collection" then
					table.insert(pending, {
						id = entry.meta.metabase_id,
						path = entry.path,
					})
				end
			end
			fetch_next()
		end)
	end

	fetch_next()
end

local function make_previewer()
	return previewers.new_buffer_previewer({
		title = "Metabase preview",
		define_preview = function(self, entry)
			self.metabase_preview_generation = (self.metabase_preview_generation or 0) + 1
			local generation = self.metabase_preview_generation
			local buffer = self.state.bufnr
			local item = entry.value
			local fallback = {
				"Name: " .. item.name,
				"Type: " .. item.meta.metabase_model,
				"ID: " .. item.meta.metabase_id,
				"",
				"SQL preview unavailable for this component.",
			}
			vim.api.nvim_buf_set_lines(buffer, 0, -1, false, fallback)
			vim.bo[buffer].filetype = "text"

			if item.meta.metabase_model ~= "card" then
				return
			end

			vim.api.nvim_buf_set_lines(buffer, 0, -1, false, { "Loading SQL preview..." })
			metabase.preview_item(item.meta.metabase_id, function(sql, error_message)
				if generation ~= self.metabase_preview_generation or not vim.api.nvim_buf_is_valid(buffer) then
					return
				end
				if not sql then
					fallback[5] = error_message or fallback[5]
					vim.api.nvim_buf_set_lines(buffer, 0, -1, false, fallback)
					return
				end
				vim.api.nvim_buf_set_lines(buffer, 0, -1, false, vim.split(sql, "\n", { plain = true }))
				vim.bo[buffer].filetype = "sql"
			end)
		end,
	})
end

local function open_entry(item)
	local model = item.meta.metabase_model
	local item_id = item.meta.metabase_id
	if model == "collection" then
		require("oil").open("metabase://root/collection/" .. item_id .. "/")
		return
	end

	vim.cmd.enew()
	local buffer = vim.api.nvim_get_current_buf()
	vim.api.nvim_buf_set_name(buffer, "metabase://root/item/" .. model .. "/" .. item_id)
	metabase.open_item(buffer, model, item_id)
end

function M.search()
	local active = vim.env.METABASE_ENV_ACTIVE
	if not active or active == "" or active == "0" then
		vim.notify("Metabase search is only available in a Metabase environment.", vim.log.levels.WARN, {
			title = "Metabase",
		})
		return
	end

	vim.api.nvim_echo({ { "Loading Metabase Telescope picker...", "MoreMsg" } }, false, {})
	collect_items(function(err, entries)
		vim.api.nvim_echo({}, false, {})
		if err then
			vim.notify(err, vim.log.levels.ERROR, { title = "Metabase" })
			return
		end

		pickers.new({}, {
			prompt_title = "Search Metabase",
			finder = finders.new_table({
				results = entries,
				entry_maker = function(item)
					local kind = item_type(item)
					return {
						value = item,
						display = display_name(item),
						ordinal = item.path .. " [" .. kind.label .. "] " .. item.meta.metabase_id
							.. " " .. item.meta.metabase_model,
					}
				end,
			}),
			sorter = conf.generic_sorter({}),
			previewer = make_previewer(),
			attach_mappings = function(prompt_bufnr)
				actions.select_default:replace(function()
					local selected = action_state.get_selected_entry()
					if not selected then
						return
					end
					actions.close(prompt_bufnr)
					open_entry(selected.value)
				end)
				return true
			end,
		}):find()
	end)
end

return require("telescope").register_extension({
	exports = {
		metabase = M.search,
	},
})
