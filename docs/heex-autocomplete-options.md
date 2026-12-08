# Options pour autocomplétion HTML dans LiveView/HEEx

## Option 1: cmp-emmet-vim (Recommandé)
- Plugin: `dcampos/cmp-emmet-vim`
- Intégration directe avec nvim-cmp
- Support HEEx par défaut
- Installation:
  ```lua
  dependencies = {
    'dcampos/cmp-emmet-vim',
  }
  ```
- Ajouter dans sources nvim-cmp:
  ```lua
  { name = 'emmet_vim' }
  ```

## Option 2: Next LS (LSP moderne pour Elixir)
- Meilleur support HEEx que elixir-ls
- Completions expérimentales HTML dans HEEx
- Configuration:
  ```lua
  require('lspconfig').nextls.setup({
    init_options = {
      completions = { enable = true }
    },
    filetypes = { "elixir", "eelixir", "heex" }
  })
  ```

## Option 3: elixir-tools.nvim
- Plugin: `elixir-tools/elixir-tools.nvim`
- Plugin moderne tout-en-un pour Elixir
- Intègre Next LS automatiquement
- Installation:
  ```lua
  {
    'elixir-tools/elixir-tools.nvim',
    dependencies = { 'nvim-lua/plenary.nvim' },
    config = function()
      require("elixir").setup()
    end
  }
  ```

## Ressources
- Elixir Forum guide (2025): https://elixirforum.com/t/neovim-elixir-setup-configuration-from-scratch-guide/46310
- cmp-emmet-vim: https://github.com/dcampos/cmp-emmet-vim
- Next LS: https://github.com/elixir-tools/next-ls
- elixir-tools.nvim: https://github.com/elixir-tools/elixir-tools.nvim
