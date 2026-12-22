local M = {}
local question_buffers = {}

---Show a Metabase-related error in Neovim's notification UI.
---@param message string Error text to display.
---@return nil
local function notify_error(message)
	vim.notify(message, vim.log.levels.ERROR, { title = "Metabase" })
end

local function echo_command_message(message, highlight)
	vim.api.nvim_echo({ { message, highlight or "None" } }, false, {})
end

---Format a query value as one cell in the human-readable results table.
---@param value any Value returned by the Metabase query endpoint.
---@return string Formatted cell text.
local function format_value(value)
	if value == nil or value == vim.NIL then
		return "NULL"
	end

	if type(value) == "table" then
		value = vim.json.encode(value)
	end

	-- Escape table delimiters and line breaks so values cannot corrupt the row layout.
	return (tostring(value):gsub("\\", "\\\\"):gsub("|", "\\|"):gsub("\r", "\\r"):gsub("\n", "\\n"):gsub("\t", "\\t"))
end

---Limit a displayed cell to 50 characters, marking truncated values with an ellipsis.
---@param value string Cell text to display.
---@return string Truncated cell text.
local function truncate_value(value)
	if vim.fn.strchars(value) > 50 then
		return vim.fn.strcharpart(value, 0, 47) .. "..."
	end
	return value
end

---Render cells as a delimited row with each column padded to its calculated width.
---@param cells string[] Cell text for one row.
---@param widths integer[] Display widths for each column.
---@return string Rendered table row.
local function render_row(cells, widths)
	local padded_cells = {}
	for index, cell in ipairs(cells) do
		local padding = widths[index] - vim.fn.strdisplaywidth(cell)
		table.insert(padded_cells, cell .. string.rep(" ", padding))
	end
	return table.concat(padded_cells, " | ")
end

---Decode JSON emitted by mb, reporting malformed output without raising an editor error.
---@param output string Raw JSON from mb stdout.
---@param subject string Short label used in the error message.
---@return table|nil decoded Decoded JSON value, if valid.
---@return string|nil error_message Decode error text, if invalid.
local function decode_json(output, subject)
	local ok, decoded = pcall(vim.json.decode, output)
	if not ok then
		return nil, string.format("Could not decode Metabase %s: %s", subject, tostring(decoded))
	end
	if type(decoded) ~= "table" then
		return nil, string.format("Metabase returned an unexpected %s response.", subject)
	end
	return decoded
end

---Run an mb command with the configured profile and report its result on Neovim's main loop.
---@param args string[] Arguments following the `mb` executable.
---@param stdin string|nil Optional JSON request body.
---@param callback fun(result: { code: integer, stdout: string, stderr: string }): nil Completion handler.
function M.run_cli(args, stdin, callback)
	local command = { "mb" }
	vim.list_extend(command, args)
	vim.list_extend(command, { "--profile", tostring(vim.g.metabase_profile or "default") })
	vim.system(command, { text = true, stdin = stdin }, function(result)
		vim.schedule(function()
			callback(result)
		end)
	end)
end

---Extract the SQL text from either supported Metabase native-query representation.
---@param dataset_query table Saved question query data.
---@return string|nil sql Native SQL when this is a supported native question.
---@return fun(string): table|nil update_query Function creating an updated query payload.
local function native_query_accessors(dataset_query)
	local native = dataset_query.native
	if type(native) == "table" and type(native.query) == "string" then
		return native.query, function(sql)
			local updated = vim.deepcopy(dataset_query)
			updated.native.query = sql
			return updated
		end
	end

	if type(native) == "string" then
		return native, function(sql)
			local updated = vim.deepcopy(dataset_query)
			updated.native = sql
			return updated
		end
	end

	local stages = type(dataset_query.stages) == "table" and dataset_query.stages or {}
	for index, stage in ipairs(stages) do
		if type(stage) == "table" and stage["lib/type"] == "mbql.stage/native" and type(stage.native) == "string" then
			local stage_index = index
			return stage.native, function(sql)
				local updated = vim.deepcopy(dataset_query)
				updated.stages[stage_index].native = sql
				return updated
			end
		end
	end
end

---Set a buffer's contents and options for an unsupported Metabase item.
---@param bufnr integer Buffer to display the unsupported-format message in.
---@param message string Message to display and notify.
---@return nil
local function show_unsupported_item(bufnr, message, level)
	if not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	message = message:gsub("[%c]+", " ")
	vim.bo[bufnr].modifiable = true
	vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { message })
	vim.bo[bufnr].filetype = "text"
	vim.bo[bufnr].modified = false
	vim.bo[bufnr].modifiable = false
	vim.bo[bufnr].readonly = true
	vim.notify(message, level or vim.log.levels.WARN, { title = "Metabase" })
end

local function fetch_native_question(item_id, callback)
	M.run_cli({ "card", "get", tostring(item_id), "--json", "--full" }, nil, function(result)
		if result.code ~= 0 then
			local message = result.stderr ~= "" and result.stderr or result.stdout
			message = message:gsub("%s+$", "")
			if message == "" then
				message = "mb card get exited with status " .. result.code .. "."
			end
			callback(nil, nil, nil, "Unable to load Metabase question: " .. message, vim.log.levels.ERROR)
			return
		end

		local response, decode_error = decode_json(result.stdout, "card")
		if not response then
			callback(nil, nil, nil, decode_error, vim.log.levels.ERROR)
			return
		end
		local card = type(response.data) == "table" and response.data or response
		if type(card.card) == "table" then
			card = card.card
		end
		if card.type ~= "question" or type(card.dataset_query) ~= "table" then
			callback(nil, nil, nil, "Unable to open this Metabase card: format not supported.", vim.log.levels.WARN)
			return
		end

		local sql, update_query = native_query_accessors(card.dataset_query)
		if not sql then
			callback(nil, nil, nil, "Unable to open this Metabase question: query format not supported.", vim.log.levels.WARN)
			return
		end

		callback(card, sql, update_query)
	end)
end

function M.preview_item(item_id, callback)
	fetch_native_question(item_id, function(_, sql, _, error_message)
		callback(sql, error_message)
	end)
end

---Load a Metabase card or report that the selected item type is unsupported.
---@param bufnr integer Target normal buffer.
---@param model string Metabase collection item model.
---@param item_id string|integer Metabase item identifier.
---@param on_complete? fun(filetype: string|nil): nil Called after the buffer read has finished.
---@return nil
function M.open_item(bufnr, model, item_id, on_complete)
	if vim.api.nvim_buf_is_valid(bufnr) then
		vim.b[bufnr].metabase_managed = true
	end

	local function finish_read(filetype)
		if on_complete then
			on_complete(filetype)
		elseif filetype and vim.api.nvim_buf_is_valid(bufnr) then
			vim.bo[bufnr].filetype = filetype
		end
	end

	if model ~= "card" then
		show_unsupported_item(bufnr, string.format("Unable to open Metabase %s: format not supported.", model))
		finish_read("text")
		return
	end

	fetch_native_question(item_id, function(card, sql, update_query, error_message, error_level)
		if not vim.api.nvim_buf_is_valid(bufnr) then
			finish_read()
			return
		end
		if not card then
			show_unsupported_item(bufnr, error_message, error_level)
			finish_read("text")
			return
		end

		question_buffers[bufnr] = {
			card = card,
			sql = sql,
			update_query = update_query,
			saving = false,
		}
		vim.bo[bufnr].modifiable = true
		vim.bo[bufnr].readonly = false
		vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(sql, "\n", { plain = true }))
		vim.bo[bufnr].buftype = ""
		vim.bo[bufnr].buflisted = true
		vim.bo[bufnr].bufhidden = "hide"
		vim.bo[bufnr].swapfile = false
		vim.bo[bufnr].modified = false
		vim.b[bufnr].metabase_question_id = card.id or item_id
		finish_read("sql")
	end)
end

---Reload the active Metabase SQL question from the server.
---@param bufnr integer Buffer containing the editable question SQL.
---@return nil
function M.reload_question(bufnr)
	local state = question_buffers[bufnr]
	if not state or not vim.api.nvim_buf_is_valid(bufnr) then
		notify_error("This buffer is not an editable Metabase SQL question.")
		return
	end
	if state.saving then
		vim.notify("Cannot reload while a Metabase question save is in progress.", vim.log.levels.WARN, {
			title = "Metabase",
		})
		return
	end
	if state.reloading then
		vim.notify("A Metabase question reload is already in progress.", vim.log.levels.WARN, {
			title = "Metabase",
		})
		return
	end
	if vim.bo[bufnr].modified
		and vim.fn.confirm("Reload from Metabase? Unsaved changes in this buffer will be lost.", "&Reload\n&Cancel", 2) ~= 1
	then
		return
	end

	local changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
	state.reloading = true
	fetch_native_question(vim.b[bufnr].metabase_question_id, function(card, sql, update_query, error_message, error_level)
		state.reloading = false
		if not vim.api.nvim_buf_is_valid(bufnr) then
			return
		end
		if not card then
			vim.notify(error_message, error_level, { title = "Metabase" })
			return
		end
		if vim.api.nvim_buf_get_changedtick(bufnr) ~= changedtick and vim.bo[bufnr].modified
			and vim.fn.confirm(
				"Buffer changed while reloading. Discard these changes and use Metabase's version?",
				"&Reload\n&Cancel",
				2
			) ~= 1
		then
			return
		end

		state.card = card
		state.sql = sql
		state.update_query = update_query
		vim.bo[bufnr].modifiable = true
		vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(sql, "\n", { plain = true }))
		vim.bo[bufnr].modified = false
		vim.api.nvim_echo({
			{ "Reloaded Metabase question: " .. tostring(card.name or vim.b[bufnr].metabase_question_id), "None" },
		}, false, {})
	end)
end

---Save a native SQL question buffer, serializing writes and retaining dirty state on failure.
---@param bufnr integer Buffer containing the editable question SQL.
---@return nil
function M.write_question(bufnr)
	local state = question_buffers[bufnr]
	if not state or not vim.api.nvim_buf_is_valid(bufnr) then
		echo_command_message("This buffer is not an editable Metabase SQL question.", "ErrorMsg")
		return
	end
	if state.reloading then
		echo_command_message("Cannot save while a Metabase question reload is in progress.", "WarningMsg")
		return
	end
	if state.saving then
		vim.bo[bufnr].modified = true
		echo_command_message("Metabase question save is already in progress.", "WarningMsg")
		return
	end

	local sql = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
	if sql == state.sql then
		vim.bo[bufnr].modified = false
		echo_command_message("Metabase question is already up to date.")
		return
	end

	local bufname = vim.api.nvim_buf_get_name(bufnr)
	vim.cmd.doautocmd({ args = { "BufWritePre", bufname }, mods = { silent = true } })
	sql = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
	if sql == state.sql then
		vim.bo[bufnr].modified = false
		echo_command_message("Metabase question is already up to date.")
		return
	end

	local dataset_query = state.update_query(sql)
	if not dataset_query then
		echo_command_message("Could not update the Metabase question query.", "ErrorMsg")
		return
	end
	local card_id = state.card.id or vim.b[bufnr].metabase_question_id
	if not card_id then
		echo_command_message("Metabase question has no identifier; changes were not saved.", "ErrorMsg")
		return
	end

	state.saving = true
	local body = vim.json.encode({ dataset_query = dataset_query })
	M.run_cli({ "card", "update", tostring(card_id), "--json" }, body, function(result)
		state.saving = false
		if not vim.api.nvim_buf_is_valid(bufnr) then
			return
		end
		if result.code ~= 0 then
			local message = result.stderr ~= "" and result.stderr or result.stdout
			message = message:gsub("%s+$", "")
			if message == "" then
				message = "mb card update exited with status " .. result.code .. "."
			end
			echo_command_message("Could not save Metabase question: " .. message, "ErrorMsg")
			vim.bo[bufnr].modified = true
			return
		end

		state.sql = sql
		state.card.dataset_query = dataset_query
		local current_sql = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
		local save_again = current_sql ~= sql
		if not save_again then
			vim.bo[bufnr].modified = false
		else
			vim.bo[bufnr].modified = true
		end
		vim.cmd.doautocmd({ args = { "BufWritePost", bufname }, mods = { silent = true } })
		echo_command_message("Saved Metabase question: " .. tostring(state.card.name or card_id))
		if save_again then
			M.write_question(bufnr)
		end
	end)
end

vim.api.nvim_create_augroup("MetabaseQuestionBuffers", { clear = true })
vim.api.nvim_create_autocmd("BufWipeout", {
	group = "MetabaseQuestionBuffers",
	callback = function(params)
		question_buffers[params.buf] = nil
	end,
})

local query_error_namespace = vim.api.nvim_create_namespace("metabase-query-error")
local results_buffer
local results_wrap_states = {}
local query_generation = 0
local active_spinner_generation
local query_spinner_timer

local function restore_results_wrap(window)
	local state = results_wrap_states[window]
	if not state then
		return
	end
	if vim.api.nvim_win_is_valid(window) then
		vim.wo[window].wrap = state.previous
	end
	if state.autocmd and vim.api.nvim_get_autocmds({ id = state.autocmd })[1] then
		vim.api.nvim_del_autocmd(state.autocmd)
	end
	results_wrap_states[window] = nil
end

local function set_results_wrap(window, buffer, wrap)
	local state = results_wrap_states[window]
	if state and state.buffer ~= buffer then
		restore_results_wrap(window)
		state = nil
	end
	if state then
		vim.wo[window].wrap = wrap
		return
	end

	local previous = vim.wo[window].wrap
	if previous == wrap then
		return
	end
	local autocmd = vim.api.nvim_create_autocmd("BufWinLeave", {
		buffer = buffer,
		callback = function()
			if not vim.api.nvim_win_is_valid(window) then
				results_wrap_states[window] = nil
				return
			end
			if vim.api.nvim_win_get_buf(window) ~= buffer then
				vim.wo[window].wrap = previous
				local state = results_wrap_states[window]
				if state and state.autocmd and vim.api.nvim_get_autocmds({ id = state.autocmd })[1] then
					vim.api.nvim_del_autocmd(state.autocmd)
				end
				results_wrap_states[window] = nil
			end
		end,
	})
	results_wrap_states[window] = {
		buffer = buffer,
		previous = previous,
		autocmd = autocmd,
	}
	vim.wo[window].wrap = wrap
end

local function open_results_buffer(lines, filetype, wrap)
	local is_json = filetype == "json"
	local buffer = results_buffer
	if not buffer or not vim.api.nvim_buf_is_valid(buffer) then
		vim.cmd("botright new")
		buffer = vim.api.nvim_get_current_buf()
		results_buffer = buffer
	else
		local window
		for _, candidate in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
			if vim.api.nvim_win_get_buf(candidate) == buffer then
				window = candidate
				break
			end
		end
		if window then
			vim.api.nvim_set_current_win(window)
		else
			vim.cmd("botright split")
			vim.api.nvim_win_set_buf(vim.api.nvim_get_current_win(), buffer)
		end
	end

	local window = vim.api.nvim_get_current_win()
	vim.bo[buffer].modifiable = true
	vim.bo[buffer].readonly = false
	vim.api.nvim_buf_set_name(buffer, is_json and (vim.fn.tempname() .. ".json") or ("Metabase Results " .. buffer))
	vim.bo[buffer].buftype = is_json and "" or "nofile"
	vim.b[buffer].metabase_managed = true
	vim.bo[buffer].bufhidden = "hide"
	vim.bo[buffer].buflisted = false
	vim.bo[buffer].swapfile = false
	vim.bo[buffer].filetype = filetype or "text"
	vim.api.nvim_buf_set_lines(buffer, 0, -1, false, lines)
	vim.api.nvim_buf_clear_namespace(buffer, query_error_namespace, 0, -1)
	vim.bo[buffer].modified = false
	vim.bo[buffer].modifiable = is_json
	vim.bo[buffer].readonly = not is_json
	if is_json and not vim.b[buffer].metabase_write_guard then
		vim.b[buffer].metabase_write_guard = true
		vim.api.nvim_create_autocmd("BufWriteCmd", {
			buffer = buffer,
			callback = function()
				vim.api.nvim_err_writeln("Metabase result buffers cannot be saved with :w.")
			end,
		})
	end
	set_results_wrap(window, buffer, wrap == true)
	return buffer
end

local function stop_query_spinner(generation)
	if generation and active_spinner_generation ~= generation then
		return
	end
	active_spinner_generation = nil
	if query_spinner_timer then
		query_spinner_timer:stop()
		query_spinner_timer:close()
		query_spinner_timer = nil
	end
end

local function show_query_pending()
	query_generation = query_generation + 1
	local generation = query_generation
	stop_query_spinner()
	local frames = { "|", "/", "-", "\\" }
	local frame_index = 1
	local buffer = open_results_buffer({ "Running Metabase query |", "", "Waiting for response..." })
	active_spinner_generation = generation

	query_spinner_timer = vim.uv.new_timer()
	query_spinner_timer:start(100, 100, function()
		frame_index = frame_index % #frames + 1
		vim.schedule(function()
			if active_spinner_generation ~= generation or not vim.api.nvim_buf_is_valid(buffer) then
				return
			end
			vim.bo[buffer].modifiable = true
			vim.bo[buffer].readonly = false
			vim.api.nvim_buf_set_lines(buffer, 0, 1, false, { "Running Metabase query " .. frames[frame_index] })
			vim.bo[buffer].modifiable = false
			vim.bo[buffer].readonly = true
		end)
	end)
	return generation
end

local function display_query_error(message, submitted_sql)
	message = tostring(message or ""):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("%s+$", "")
	if message == "" then
		message = "The query failed without returning an error message."
	end

	local decoded_ok, response = pcall(vim.json.decode, message)
	if decoded_ok then
		local response_object
		if type(response) == "table" and message:match("^%s*{") then
			response_object = response
		else
			response_object = { response = response }
		end

		response_object.submittedSql = nil
		local encoded_response = vim.json.encode(response_object)
		local separator = encoded_response:sub(-2, -2) == "{" and "" or ","
		-- Append manually because JSON object key order is not guaranteed by the encoder.
		message = encoded_response:sub(1, -2)
			.. separator
			.. vim.json.encode("submittedSql")
			.. ":"
			.. vim.json.encode(submitted_sql == nil and vim.NIL or submitted_sql)
			.. "}"
		open_results_buffer(vim.split(message, "\n", { plain = true }), "json", true)
		return
	end

	local lines = { "Metabase XTDB query failed", "" }
	vim.list_extend(lines, vim.split(message, "\n", { plain = true }))
	if submitted_sql then
		vim.list_extend(lines, { "", "Submitted SQL:", "" })
		vim.list_extend(lines, vim.split(submitted_sql, "\n", { plain = true }))
	end
	local buffer = open_results_buffer(lines, nil, true)
	for line = 0, #lines - 1 do
		vim.api.nvim_buf_add_highlight(buffer, query_error_namespace, "DiagnosticError", line, 0, -1)
	end
end

---Render a successful mb query response in a read-only horizontal split.
---@param result { stdout: string } Completed mb process result.
---@return nil
local function display_results(result, submitted_sql)
	local response, decode_error = decode_json(result.stdout, "query results")
	if not response then
		display_query_error(decode_error, submitted_sql)
		return
	end

	local data = response.data
	if type(response.error) == "string" and response.error ~= "" then
		display_query_error(result.stdout, submitted_sql)
		return
	end
	if type(data) ~= "table" or type(data.cols) ~= "table" or type(data.rows) ~= "table" then
		display_query_error(result.stdout, submitted_sql)
		return
	end

	local columns = {}
	for _, column in ipairs(data.cols) do
		table.insert(columns, truncate_value(format_value(column.display_name or column.name or "")))
	end

	local widths = {}
	for index, column in ipairs(columns) do
		widths[index] = vim.fn.strdisplaywidth(column)
	end

	local formatted_rows = {}
	for _, row in ipairs(data.rows) do
		local formatted_row = {}
		for index = 1, #columns do
			local cell = truncate_value(format_value(row[index]))
			formatted_row[index] = cell
			widths[index] = math.max(widths[index], vim.fn.strdisplaywidth(cell))
		end
		table.insert(formatted_rows, formatted_row)
	end

	local lines = {
		"Metabase XTDB query results",
		string.format("Rows: %d", #data.rows),
	}
	if data.rows_truncated and data.rows_truncated > 0 then
		table.insert(lines, string.format("Additional rows omitted: %d", data.rows_truncated))
	end
	table.insert(lines, "")

	if #columns > 0 then
		table.insert(lines, render_row(columns, widths))
		local separators = {}
		for index = 1, #columns do
			table.insert(separators, string.rep("-", widths[index]))
		end
		table.insert(lines, table.concat(separators, " | "))
		for _, row in ipairs(formatted_rows) do
			table.insert(lines, render_row(row, widths))
		end
	elseif #data.rows == 0 then
		table.insert(lines, "Query returned no rows.")
	end

	open_results_buffer(lines)
end

---Format an mb process failure, using stderr when available.
---@param result { code: integer, stdout: string, stderr: string } Completed mb process result.
---@param command string Command name for the fallback message.
---@return string
local function cli_failure_message(result, command)
	local message = result.stderr ~= "" and result.stderr or result.stdout
	message = message:gsub("%s+$", "")
	if message == "" then
		message = string.format("mb %s exited with status %d.", command, result.code)
	end
	return message
end

---Display an mb process failure as a notification.
---@param result { code: integer, stdout: string, stderr: string } Completed mb process result.
---@param command string Command name for the fallback message.
---@return nil
local function report_cli_failure(result, command)
	notify_error(cli_failure_message(result, command))
end

local function query_failure_message(result)
	for _, output in ipairs({ result.stdout, result.stderr }) do
		if output and output:match("%S") and pcall(vim.json.decode, output) then
			return output
		end
	end
	return cli_failure_message(result, "query")
end

---Handle an mb query completion after returning to Neovim's main event loop.
---@param result { code: integer, stdout: string, stderr: string } Completed mb process result.
---@return nil
local function on_query_complete(result, submitted_sql, generation)
	---@return nil
	local function display_query_result()
		if generation ~= query_generation then
			return
		end
		stop_query_spinner(generation)
		if result.code ~= 0 then
			display_query_error(query_failure_message(result), submitted_sql)
			return
		end
		display_results(result, submitted_sql)
	end
	vim.schedule(display_query_result)
end

---Run SQL as a Metabase native-query stage using the selected profile and database.
---@param sql string Full SQL text from the current buffer.
---@param database_id integer Metabase database ID.
---@param profile string Name of the configured mb profile.
---@return nil
local function run_query(sql, database_id, profile)
	local body = {
		["lib/type"] = "mbql/query",
		database = database_id,
		stages = {
			{
				["lib/type"] = "mbql.stage/native",
				native = sql,
			},
		},
	}

	-- Stdin avoids writing the user's query to a temporary file.
	local generation = show_query_pending()
	local ok, process_or_error = pcall(vim.system, { "mb", "query", "--json", "--full", "--max-bytes=1048576", "--profile", profile }, {
		text = true,
		stdin = vim.json.encode(body),
	}, function(result)
		on_query_complete(result, sql, generation)
	end)
	if not ok then
		on_query_complete({ code = 127, stdout = "", stderr = tostring(process_or_error) }, sql, generation)
	end
end

---Handle the selected candidate, or preserve the editor state if selection was cancelled.
---@param sql string Full SQL text to execute.
---@param profile string Name of the configured mb profile.
---@param candidates table[] Candidate XTDB database records.
---@param choice string|nil Selected display label.
---@param index integer|nil Selected item index.
---@return nil
local function on_database_selected(sql, profile, candidates, choice, index)
	if choice and index then
		run_query(sql, candidates[index].id, profile)
	end
end

---Create a documented picker callback bound to the SQL and candidate databases.
---@param sql string Full SQL text to execute.
---@param profile string Name of the configured mb profile.
---@param candidates table[] Candidate XTDB database records.
---@return fun(choice: string|nil, index: integer|nil): nil Database picker callback.
local function make_database_selection_handler(sql, profile, candidates)
	---Forward a user's picker selection to the database runner.
	---@param choice string|nil Selected display label.
	---@param index integer|nil Selected item index.
	---@return nil
	local function handle_selection(choice, index)
		on_database_selected(sql, profile, candidates, choice, index)
	end
	return handle_selection
end

---Process the `mb db list` response and resolve one XTDB database.
---@param result { code: integer, stdout: string, stderr: string } Completed mb process result.
---@param sql string Full SQL text to execute.
---@param profile string Name of the configured mb profile.
---@return nil
local function handle_database_list(result, sql, profile)
	if result.code ~= 0 then
		report_cli_failure(result, "db list")
		return
	end

	local response, decode_error = decode_json(result.stdout, "database list")
	if not response then
		notify_error(decode_error)
		return
	end

	local databases = response.data
	if type(databases) ~= "table" then
		notify_error("Metabase returned an unexpected database list.")
		return
	end

	local candidates = {}
	for _, database in ipairs(databases) do
        table.insert(candidates, database)
	end

	if #candidates == 0 then
		notify_error("No database found. Set vim.g.metabase_database_id to its Metabase database ID.")
		return
	end

	if #candidates == 1 then
		run_query(sql, candidates[1].id, profile)
		return
	end

    table.sort(candidates, function(a, b)
        return a.id < b.id
    end)

	local choices = {}
	for _, database in ipairs(candidates) do
		table.insert(choices, string.format("%s (ID %s)", database.name, database.id))
	end
	vim.ui.select(choices, { prompt = "Choose database:" },
		make_database_selection_handler(sql, profile, candidates))
end

---Create the asynchronous `mb db list` callback for a query invocation.
---@param sql string Full SQL text to execute.
---@param profile string Name of the configured mb profile.
---@return fun(result: { code: integer, stdout: string, stderr: string }): nil Process completion callback.
local function make_database_list_handler(sql, profile)
	---Schedule database processing outside Neovim's process callback context.
	---@param result { code: integer, stdout: string, stderr: string } Completed mb process result.
	---@return nil
	local function on_database_list(result)
		---@return nil
		local function process_database_list()
			handle_database_list(result, sql, profile)
		end
		vim.schedule(process_database_list)
	end
	return on_database_list
end

---Find the XTDB database through mb or use the explicitly configured database ID.
---@param sql string Full SQL text to execute.
---@param profile string Name of the configured mb profile.
---@return nil
local function find_database(sql, profile)
	if vim.g.metabase_database_id ~= nil then
		local database_id = tonumber(vim.g.metabase_database_id)
		if not database_id then
			notify_error("vim.g.metabase_database_id must be a numeric Metabase database ID.")
			return
		end
		run_query(sql, database_id, profile)
		return
	end

	-- Match either the driver name or database label; prompt instead of guessing when ambiguous.
	vim.system({ "mb", "db", "list", "--json", "--fields=id,name,engine", "--profile", profile }, {
		text = true,
	}, make_database_list_handler(sql, profile))
end

local function native_query_template_tags(dataset_query)
	local tags
	if type(dataset_query.native) == "table" then
		tags = dataset_query.native["template-tags"]
	end
	for _, stage in ipairs(dataset_query.stages or {}) do
		if type(stage) == "table" and stage["lib/type"] == "mbql.stage/native" then
			tags = stage["template-tags"] or tags
			break
		end
	end
	if type(tags) ~= "table" then
		return {}
	end

	local parameters = {}
	for key, tag in pairs(tags) do
		if type(tag) == "table" then
			local name = tag.name or (type(key) == "string" and key)
			local tag_type = tag.type
			if type(name) == "string"
				and (tag_type == "dimension" or tag_type == "text" or tag_type == "number"
					or tag_type == "date" or tag_type == "boolean")
			then
				local parameter_tag = vim.deepcopy(tag)
				parameter_tag.name = name
				table.insert(parameters, parameter_tag)
			end
		end
	end
	table.sort(parameters, function(left, right)
		return left.name < right.name
	end)
	return parameters
end

local function parameter_template_tag_name(parameter)
	local target = type(parameter) == "table" and parameter.target
	local target_ref = type(target) == "table" and target[2]
	if type(target_ref) == "table" and target_ref[1] == "template-tag" then
		return target_ref[2]
	end
end

local function parameter_definition(card, tag)
	for _, parameter in ipairs(card.parameters or {}) do
		if parameter_template_tag_name(parameter) == tag.name
			or (tag.id ~= nil and parameter.id == tag.id)
		then
			return parameter
		end
	end
end

local function parameter_type(tag, definition)
	if definition and type(definition.type) == "string" then
		return definition.type
	end
	if type(tag["widget-type"]) == "string" then
		return tag["widget-type"]
	end
	return ({
		text = "category",
		number = "number/=",
		date = "date/single",
		boolean = "boolean/=",
	})[tag.type]
end

local function resolve_question_parameters(card, args)
	local tags = native_query_template_tags(card.dataset_query)
	local definitions = {}
	local by_name = {}
	local tags_by_name = {}
	for _, tag in ipairs(tags) do
		if by_name[tag.name] then
			return nil, "The saved Metabase question has duplicate parameter tags named " .. tag.name .. "."
		end
		tags_by_name[tag.name] = tag
		local stored = parameter_definition(card, tag)
		local param_type = parameter_type(tag, stored)
		local parameter_id = stored and stored.id
		if parameter_id == nil or parameter_id == vim.NIL then
			parameter_id = tag.id
		end
		if parameter_id == nil or parameter_id == vim.NIL then
			return nil, "Could not determine the Metabase parameter id for " .. tag.name .. "."
		end
		local target = stored and stored.target
		if type(target) ~= "table" then
			local target_type = tag.type == "dimension" and "dimension" or "variable"
			target = { target_type, { "template-tag", tag.name } }
		end
		if type(param_type) ~= "string" then
			return nil, "Could not determine the Metabase parameter type for " .. tag.name .. "."
		end

		local definition = {
			id = parameter_id,
			name = tag.name,
			label = tag["display-name"] or tag.name,
			default = tag.default,
			type = param_type,
			target = target,
		}
		table.insert(definitions, definition)
		by_name[tag.name] = definition
	end

	for _, stored in ipairs(card.parameters or {}) do
		if type(stored) == "table" then
			local name = parameter_template_tag_name(stored)
			local target = stored.target
			if type(name) == "string"
				and type(target) == "table"
				and (target[1] == "variable" or target[1] == "dimension")
				and not by_name[name]
			then
				local tag = tags_by_name[name]
				local id = stored.id or (tag and tag.id)
				local param_type = parameter_type(tag or {}, stored)
				if id == nil or id == vim.NIL then
					return nil, "Could not determine the Metabase parameter id for " .. name .. "."
				end
				if type(param_type) ~= "string" then
					return nil, "Could not determine the Metabase parameter type for " .. name .. "."
				end
				local definition = {
					id = id,
					name = name,
					label = tag and (tag["display-name"] or tag.name) or name,
					default = tag and tag.default,
					type = param_type,
					target = target,
				}
				table.insert(definitions, definition)
				by_name[name] = definition
			end
		end
	end
	table.sort(definitions, function(left, right)
		return left.name < right.name
	end)

	local values = {}
	for _, arg in ipairs(args) do
		local name, value = arg:match("^([^=]+)=(.*)$")
		if not name then
			return nil, "Expected parameter arguments in name=value form."
		end
		if not by_name[name] then
			local available = vim.tbl_keys(by_name)
			table.sort(available)
			local suffix = #available > 0 and (" Available parameters: " .. table.concat(available, ", ") .. ".") or ""
			return nil, "Unknown Metabase parameter: " .. name .. "." .. suffix
		end
		if values[name] ~= nil then
			return nil, "Metabase parameter was supplied more than once: " .. name .. "."
		end
		values[name] = value
	end

	if #args > 0 and #args ~= #definitions then
		local missing = {}
		for _, definition in ipairs(definitions) do
			if values[definition.name] == nil then
				table.insert(missing, definition.name)
			end
		end
		return nil, "Supply every parameter or none; missing: " .. table.concat(missing, ", ") .. "."
	end

	if #args == 0 then
		for _, definition in ipairs(definitions) do
			values[definition.name] = vim.fn.input(definition.label .. ": ", tostring(definition.default or ""))
		end
	end

	local parameters = {}
	for _, definition in ipairs(definitions) do
		table.insert(parameters, {
			id = definition.id,
			type = definition.type,
			target = definition.target,
			value = values[definition.name],
		})
	end
	return parameters
end

local function run_saved_question_query(card_id, sql, parameters, profile)
	local args = {
		"mb",
		"card",
		"query",
		tostring(card_id),
		"--json",
		"--full",
		"--max-bytes=1048576",
		"--profile",
		profile,
	}
	if #parameters > 0 then
		vim.list_extend(args, { "--parameters", vim.json.encode(parameters) })
	end

	local generation = show_query_pending()
	local ok, process_or_error = pcall(vim.system, args, { text = true }, function(result)
		on_query_complete(result, sql, generation)
	end)
	if not ok then
		on_query_complete({ code = 127, stdout = "", stderr = tostring(process_or_error) }, sql, generation)
	end
end

---Run the entire current SQL buffer through mb and display the returned rows.
---@return nil
function M.run()
	local sql = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
	if not sql:match("%S") then
		notify_error("The SQL buffer is empty.")
		return
	end

	-- The standard mb profile is the default; set vim.g.metabase_profile for another profile.
	local profile = tostring(vim.g.metabase_profile or "default")
	find_database(sql, profile)
end

---Run the current saved Metabase question with native template-tag parameters.
---@param args? string[] name=value arguments; prompt for all values when omitted.
---@return nil
function M.run_question(args)
	local bufnr = vim.api.nvim_get_current_buf()
	local state = question_buffers[bufnr]
	if not state or not vim.api.nvim_buf_is_valid(bufnr) then
		notify_error("This command only works in a saved Metabase question buffer.")
		return
	end

	local sql = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
	if sql ~= state.sql then
		notify_error("Save the Metabase question before running it with parameters.")
		return
	end

	local card_id = state.card.id or vim.b[bufnr].metabase_question_id
	if not card_id then
		notify_error("The saved Metabase question has no identifier.")
		return
	end

	local parameters, parameter_error = resolve_question_parameters(state.card, args or {})
	if not parameters then
		notify_error(parameter_error)
		return
	end

	local profile = tostring(vim.g.metabase_profile or "default")
	run_saved_question_query(card_id, sql, parameters, profile)
end

---Open the virtual Metabase collection browser in Oil.
---@return nil
function M.browse()
	require("oil").open("metabase://root/")
end

vim.api.nvim_create_user_command("MetabaseRun", M.run, {
	desc = "Run this SQL buffer against XTDB with the Metabase CLI",
})
vim.api.nvim_create_user_command("MetabaseRunQuestion", function(opts)
	M.run_question(opts.fargs)
end, {
	desc = "Run the saved Metabase question with template-tag parameters",
	nargs = "*",
})
vim.api.nvim_create_user_command("MetabaseBrowse", M.browse, {
	desc = "Browse Metabase collections and questions in Oil",
})
vim.api.nvim_create_user_command("MetabaseOpen", function(opts)
	local card_id = opts.args
	local name = "metabase://root/item/card/" .. card_id
	local bufnr = vim.fn.bufnr(name)
	if bufnr > 0 then
		vim.api.nvim_set_current_buf(bufnr)
		return
	end

	bufnr = vim.api.nvim_create_buf(true, false)
	vim.api.nvim_set_current_buf(bufnr)
	vim.api.nvim_buf_set_name(bufnr, name)
	M.open_item(bufnr, "card", card_id)
end, {
	desc = "Open a Metabase question by card ID in a new buffer",
	nargs = 1,
})
vim.api.nvim_create_user_command("MetabaseReload", function()
	M.reload_question(vim.api.nvim_get_current_buf())
end, {
	desc = "Reload the current Metabase question from Metabase",
})
vim.api.nvim_create_user_command("MetabaseWrite", function()
	M.write_question(vim.api.nvim_get_current_buf())
end, {
	desc = "Save the current Metabase question to Metabase",
})

return M
