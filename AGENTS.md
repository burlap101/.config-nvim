# Repository guidance

This repository is a personal Neovim configuration.

## Structure

- `init.lua` sets editor options, bootstraps `lazy.nvim`, and loads the configuration.
- `lua/joecrowley/init.lua` is the central module loader.
- Reusable features and plugin configuration live under `lua/joecrowley/`.
- LSP server configuration lives under `lua/joecrowley/lsp/`.
- Filetype-specific settings and mappings belong in `after/ftplugin/<filetype>.lua`.
- Plugin declarations belong in `lua/joecrowley/lazy.lua`; `lazy-lock.json` records resolved versions.
- Oil and Telescope extensions live under `lua/oil/` and `lua/telescope/`.

## Change conventions

- Keep new configuration consistent with the existing module layout and nearby Lua formatting.
- Require new top-level configuration modules from `lua/joecrowley/init.lua`.
- Keep buffer-specific mappings in the matching `after/ftplugin/` file.
- Add an appropriate LuaDoc comment to every named function in Metabase-related Lua modules; document purpose and parameter/return contracts as applicable.
- Make focused changes and preserve existing user mappings, plugin choices, and local configuration.
- Avoid putting credentials or machine-specific secrets in tracked files; use Neovim globals or CLI profiles where the existing feature supports them.
- No repository test suite is configured. For Lua changes, run an appropriate Neovim syntax or headless smoke check.
- Update `README.md` when user-facing setup steps, commands, or requirements change.
