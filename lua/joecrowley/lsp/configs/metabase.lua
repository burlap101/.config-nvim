vim.lsp.config("metabase_sql", {
  cmd = { "metabase-ls", "--stdio" },
  filetypes = { "sql" },
  init_options = {
    databaseId = tonumber(vim.env.MB_DATABASE_ID),
    profile = vim.env.MB_PROFILE,
    schemaDatabases = { materialised = 141 },
  },
})
vim.lsp.enable("metabase_sql")
