local ts = require('nvim-treesitter.configs')

local parsers = {
    -- Neovim & Documentation Essentials
    "c", "lua", "vim", "vimdoc", "query", "markdown", "markdown_inline",
    "comment", "diff", "regex", "rst", "bibtex", "typst",

    -- Web Development & Frontend
    "html", "css", "scss", "javascript", "typescript", "tsx", "jsdoc",
    "json", "json5", "jsonc", "graphql", "vue", "svelte", "astro",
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
    "editorconfig", "ssh_config", "tmux", "hyprlang", "kdl",

    -- Git & Version Control
    "git_config", "git_rebase", "gitattributes", "gitcommit", "gitignore",
}

ts.setup({
    highlight = {
        enable = true,
        additional_vim_regex_highlighting = true,
    },
    indent = { enable = false },
    rainbow = { enable = true },
    playground = { enable = true },
    ensure_installed = parsers,
})
