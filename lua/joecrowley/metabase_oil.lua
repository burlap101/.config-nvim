local cache = require("oil.cache")
local constants = require("oil.constants")
local loading = require("oil.loading")
local util = require("oil.util")
local metabase = require("joecrowley.metabase")

local M = {}
local FIELD_META = constants.FIELD_META

local function display_name(item)
	local name = tostring(item.name or "[unnamed]"):gsub("[%c/]", " ")
	return name ~= "" and name or "[unnamed]"
end

local function list_collection(url, collection_id, callback)
	local items = {}
	local offset = 0

	local function fetch_page()
		local args = {
			"collection",
			"items",
			collection_id,
			"--json",
			"--limit=500",
			"--max-bytes=0",
			"--offset=" .. offset,
		}
		metabase.run_cli(args, nil, function(result)
			if result.code ~= 0 then
				local message = result.stderr ~= "" and result.stderr or result.stdout
				callback("Could not list Metabase collection items: " .. message)
				return
			end

			local ok, response = pcall(vim.json.decode, result.stdout)
			if not ok or type(response) ~= "table" or type(response.data) ~= "table"
				or type(response.has_more) ~= "boolean"
			then
				callback("Metabase returned an unexpected collection items response.")
				return
			end
			vim.list_extend(items, response.data)

			if response.has_more then
				if type(response.next_offset) ~= "number" or response.next_offset <= offset then
					callback("Metabase collection response cannot be paginated further.")
					return
				end
				offset = response.next_offset
				fetch_page()
				return
			end

			local counts = {}
			for _, item in ipairs(items) do
				if type(item) ~= "table" or (type(item.id) ~= "string" and type(item.id) ~= "number")
					or type(item.model) ~= "string" or type(item.name) ~= "string"
				then
					callback("Metabase returned an invalid collection item.")
					return
				end
				if not tostring(item.id):match("^[%w_%-]+$") or not item.model:match("^[%w_%-]+$") then
					callback("Metabase returned an item with an invalid identifier or type.")
					return
				end
				local name = display_name(item)
				counts[name] = (counts[name] or 0) + 1
			end

			local entries = {}
			for _, item in ipairs(items) do
				local name = display_name(item)
				if counts[name] > 1 then
					name = string.format("%s [%s]", name, item.id)
				end
				local entry_type = item.model == "collection" and "directory" or "file"
				local entry = cache.create_entry(url, name, entry_type)
				entry[FIELD_META] = {
					metabase_id = tostring(item.id),
					metabase_model = item.model,
				}
				table.insert(entries, entry)
			end
			callback(nil, entries)
		end)
	end

	fetch_page()
end

function M.normalize_url(url, callback)
	callback(url)
end

function M.get_parent(bufname)
	local scheme, path = util.parse_url(bufname)
	if path == "root/" then
		return bufname
	end
	local parent = path:match("^(.*)/item/[^/]+/[^/]+$")
		or path:gsub("collection/[^/]+/$", "")
	if parent == path or parent == "" then
		return scheme .. "root/"
	end
	return scheme .. util.addslash(parent)
end

function M.list(url, _, callback)
	local _, path = util.parse_url(url)
	local collection_id = "root"
	for id in path:gmatch("collection/([^/]+)/") do
		collection_id = id
	end
	list_collection(url, collection_id, callback)
end

function M.list_collection(collection_id, callback)
	list_collection("metabase://root/", collection_id, function(err, oil_entries)
		if err then
			callback(err)
			return
		end

		local entries = {}
		for _, oil_entry in ipairs(oil_entries) do
			table.insert(entries, {
				name = oil_entry[2],
				type = oil_entry[3],
				meta = oil_entry[FIELD_META],
			})
		end
		callback(nil, entries)
	end)
end

function M.is_modifiable()
	return false
end

function M.get_column()
	return nil
end

function M.get_entry_path(url, entry, callback)
	local meta = entry.meta
	if not meta or not meta.metabase_id or not meta.metabase_model then
		return callback(url)
	end

	url = util.addslash(url)
	if meta.metabase_model == "collection" then
		callback(url .. "collection/" .. meta.metabase_id .. "/")
	else
		callback(url .. "item/" .. meta.metabase_model .. "/" .. meta.metabase_id)
	end
end

function M.read_file(bufnr)
	local bufname = vim.api.nvim_buf_get_name(bufnr)
	vim.b[bufnr].metabase_managed = true
	loading.set_loading(bufnr, true)
	vim.cmd.doautocmd({ args = { "BufReadPre", bufname }, mods = { silent = true } })
	local function finish_read(filetype)
		loading.set_loading(bufnr, false)
		if vim.api.nvim_buf_is_valid(bufnr) then
			vim.cmd.doautocmd({ args = { "BufReadPost", bufname }, mods = { silent = true } })
			if filetype then
				vim.bo[bufnr].filetype = filetype
			end
		end
	end

	local _, path = util.parse_url(bufname)
	local model, item_id = path:match("item/([^/]+)/([^/]+)$")
	if not model or not item_id then
		vim.notify("Unable to open Metabase item: invalid virtual path.", vim.log.levels.ERROR, {
			title = "Metabase",
		})
		vim.bo[bufnr].modifiable = true
		vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "Unable to open Metabase item: invalid virtual path." })
		vim.bo[bufnr].filetype = "text"
		vim.bo[bufnr].modified = false
		vim.bo[bufnr].modifiable = false
		vim.bo[bufnr].readonly = true
		finish_read("text")
		return
	end
	metabase.open_item(bufnr, model, item_id, finish_read)
end

function M.write_file()
	vim.api.nvim_err_writeln("Standard :w is disabled for Metabase buffers; use :MetabaseWrite for saved SQL questions.")
end

return M
