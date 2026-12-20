---Run the current SQL buffer through the Metabase query workflow.
---@return nil
local function run_metabase_query()
	require("joecrowley.metabase").run()
end

vim.keymap.set("n", "<leader>mr", run_metabase_query, {
	buffer = true,
	desc = "Metabase: Run SQL against XTDB",
})

vim.keymap.set("n", "<leader>mq", function()
	require("joecrowley.metabase").run_question({})
end, {
	buffer = true,
	desc = "Metabase: Run saved question with parameters",
})
