# todotxt.nvim

todotxt.nvim manages todo.txt tasks in Neovim. It provides task actions, sorting, and LSP features.

## Installation

Install the plugin with [vim.pack](https://neovim.io/doc/user/usr_05.html#vim.pack) on Neovim 0.13 or newer:

```lua
vim.pack.add({ "https://github.com/phrmendes/todotxt.nvim" })
```

Neovim 0.13 reads the `pkg.json` manifest. `vim.pack` does not install dependencies automatically.

The default parser uses Lua patterns. Install the [todotxt Tree-sitter parser](https://github.com/arnarg/tree-sitter-todotxt) for Tree-sitter parsing and highlighting.

For Nix, add the plugin package from the flake:

```nix
inputs.todotxt.url = "github:phrmendes/todotxt.nvim";
# Add inputs.todotxt.packages.${pkgs.system}.todotxt-nvim to your Neovim plugins.
```

## Setup

```lua
vim.filetype.add({
  filename = {
    ["todo.txt"] = "todotxt",
    ["done.txt"] = "todotxt"
  },
})

require("todotxt").setup()
```

Run `:TodoTxt` to open the todo file. Run `:checkhealth todotxt` to check the installation.

For configuration, commands, ghost text, and LSP features, see [`:help todotxt`](doc/todotxt.txt).

## License

Apache-2.0. See [LICENSE](LICENSE).
