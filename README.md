# minischeme.nvim

Tiny Neovim plugin for layering a small YAML-driven highlight override file on top of an existing colorscheme.

## Features

- Optional `inherits` colorscheme base
- Top-level named `pallette` or `palette` color variables
- YAML themes live in `colors/` and get matching `colors/<name>.lua` loaders
- Direct `highlights`, `captures`, and `links` maps
- `:MiniSchemeReload`
- Explicit theme initialization via `:MiniSchemeInit` or `setup({ ensure = true })`
- Built-in preview highlighting for literal `#rrggbb` color values in buffers

## Requirements

- Neovim with `vim.fn.yaml_decode` for full YAML support
- Without it, the built-in fallback parser supports the plugin's simple sectioned format with inline values

## Installation

### lazy.nvim

```lua
{
  "your-name/minischeme.nvim",
  config = function()
    require("minischeme").setup()
  end,
}
```

`setup()` now only initializes commands and tracking. It does not create or load a colorscheme unless you request that explicitly.

To create the managed theme files without loading them:

```lua
require("minischeme").setup({
  file = "olivetone",
  ensure = true,
})
```

To create and immediately load a managed YAML theme:

```lua
require("minischeme").setup({
  file = "olivetone",
  load = true,
})
```

You can also create the files on demand from Neovim:

```vim
:MiniSchemeInit olivetone
```

## Default File

By default the plugin can manage:

`stdpath("config") .. "/colors/minimal-colors.yaml"`

That file gets a paired loader at:

`stdpath("config") .. "/colors/minimal-colors.lua"`

If you already have an older `stdpath("config") .. "/minimal-colors.yaml"`, setup will copy it into `colors/` the first time the new path is missing.

So the theme shows up as a normal colorscheme and can be selected with:

```vim
:colorscheme minimal-colors
```

Or from Lua:

```lua
vim.cmd.colorscheme("minimal-colors")
```

If you pass a bare name such as `olivetone` or `olivetone.yaml`, minischeme resolves it into `stdpath("config") .. "/colors/"`, rather than the current working directory.

## Palette Variables

You can define reusable named colors at the top of the file with either `pallette` or `palette`, then reference those names from `defaults`, `highlights`, and `captures`.

```yaml
pallette:
  foreground: "#d8dee9"
  background: "#2e3440"
  accent: "#88c0d0"
  error: "#bf616a"

defaults:
  fg: foreground
  bg: background

highlights:
  Comment:
    fg: accent
    italic: true
  ErrorMsg:
    fg: error
  String: accent
```

## Terminal Cursor

Minischeme now sets the terminal cursor color at the end of theme application on Neovim 0.10+. By default it uses `defaults.fg`, and you can override that with either `terminal_cursor` or `cursor`.

```yaml
pallette:
  foreground: "#d8dee9"
  caret: "#808080"

defaults:
  fg: foreground

terminal_cursor: caret
```
