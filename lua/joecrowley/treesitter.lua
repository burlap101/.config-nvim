local ts = require('nvim-treesitter')

local parsers = {
    -- Neovim & Documentation Essentials
    "c", "lua", "vim", "vimdoc", "query", "markdown", "markdown_inline",
    "comment", "diff", "regex", "rst", "bibtex", "typst",

    -- Web Development & Frontend
    "html", "css", "scss", "javascript", "typescript", "tsx", "jsdoc",
    "json", "json5", "graphql", "vue", "svelte", "astro",
    "angular", "prisma", "http",

    -- Systems, Compiled & Mobile Languages
    "cpp", "c_sharp", "rust", "go", "gomod", "gosum", "gowork", "zig",
    "java", "kotlin", "dart", "cuda", "arduino",
    "asm", "nasm", "llvm", "cmake", "make", "ninja", "meson",

    -- Scripting, Backend & Functional Languages
    "python", "bash", "fish", "powershell", "php", "ruby", "perl",
    "elixir", "heex", "erlang", "haskell", "ocaml", "clojure", "commonlisp",
    "fennel", "scala", "groovy", "r", "julia", "gleam", "nim",

    -- Data, Config & DevOps
    "yaml", "toml", "xml", "ini", "csv", "tsv", "sql", "dockerfile",
    "terraform", "hcl", "helm", "nix", "just", "nginx", "caddy",
    "editorconfig", "ssh_config", "hyprlang", "kdl",

    -- Git & Version Control
    "git_config", "git_rebase", "gitattributes", "gitcommit", "gitignore",
}

ts.setup()

vim.api.nvim_create_user_command('TSInstallConfigured', function()
    ts.install(parsers, { summary = true })
end, {
    desc = 'Install the configured Tree-sitter parsers',
})

local filetype_aliases = {
    bash = { 'sh' },
    c_sharp = { 'cs' },
    commonlisp = { 'lisp' },
    git_config = { 'gitconfig' },
    git_rebase = { 'gitrebase' },
    javascript = { 'javascriptreact' },
    tsx = { 'typescriptreact' },
}

for language, filetypes in pairs(filetype_aliases) do
    vim.treesitter.language.register(language, filetypes)
end

vim.api.nvim_create_autocmd('FileType', {
    pattern = '*',
    callback = function(event)
        local language = vim.treesitter.language.get_lang(vim.bo[event.buf].filetype)
        if not language then
            return
        end

        if not vim.list_contains(ts.get_installed(), language) then
            return
        end

        vim.treesitter.language.add(language)
        vim.treesitter.start(event.buf, language)
    end,
})
