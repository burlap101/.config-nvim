local metabase_active = vim.env.METABASE_ENV_ACTIVE

local enable = false
if not metabase_active or metabase_active == "" or metabase_active == "0" then
   enable = true
end

vim.lsp.enable("postgres_lsp", enable)

