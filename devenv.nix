{ pkgs, inputs, ... }:

let
  neovim = inputs.neovim-nightly.packages.${pkgs.stdenv.hostPlatform.system}.default;
  grammars = pkgs.tree-sitter.withPlugins (p: [ p.tree-sitter-todotxt ]);
in
{
  env = {
    MINI_NVIM = "${pkgs.vimPlugins.mini-nvim}";
    NVIM_RUNTIME = "${neovim}/share/nvim/runtime";
    LLS_CHECK_LEVEL = "Hint";
    LLS_LOG_PATH = "~/.cache/todotxt.nvim/luals/log";
    LLS_META_PATH = "~/.cache/todotxt.nvim/luals/meta";
    TODOTXT_GRAMMARS = grammars;
  };

  languages.lua = {
    enable = true;
    package = pkgs.luajit;
    lsp.package = pkgs.lua-language-server;
  };

  packages = with pkgs; [
    neovim
    nushell
  ];

  enterTest = "nu scripts/test.nu";

  git-hooks.hooks = {
    stylua.enable = true;
    selene.enable = true;
    luals = {
      enable = true;
      name = "luals";
      entry = "${pkgs.lua-language-server}/bin/lua-language-server --check=.";
      language = "system";
      always_run = true;
      pass_filenames = false;
    };
    nufmt.enable = true;
    nu-lint.enable = true;
    commitizen = {
      enable = true;
      name = "commitizen";
      entry = "${pkgs.commitizen}/bin/cz check --commit-msg-file";
      language = "system";
      stages = [ "commit-msg" ];
    };
    docs = {
      enable = true;
      name = "docs";
      entry = "${neovim}/bin/nvim --headless --noplugin -u ./scripts/init.lua -c 'lua MiniDoc.generate({ \"lua/todotxt/init.lua\" }, \"doc/todotxt.txt\")' -c 'qa!'";
      files = "^lua/";
      pass_filenames = false;
      language = "system";
    };
  };
}
