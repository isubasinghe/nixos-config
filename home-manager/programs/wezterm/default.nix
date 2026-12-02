{ config, pkgs, unstable, ... }:

let
  inherit (config) colorscheme;
  inherit (colorscheme) palette;
in
{
  # Existing terminals export this legacy path to their child processes.
  # Keep both entry points on the same Home Manager configuration.
  home.file.".wezterm.lua".text = ''
    local wezterm = require 'wezterm'
    local config_file = "${config.xdg.configHome}/wezterm/wezterm.lua"
    wezterm.add_to_config_reload_watch_list(config_file)
    return dofile(config_file)
  '';

  programs.wezterm = {
    enable = true;
    package = config.lib.nixGL.wrap pkgs.wezterm;
    colorSchemes = {
      "${colorscheme.slug}" = {
        foreground = "#${palette.base04}";
        background = "#${palette.base00}";

        ansi = [
          "#${palette.base01}"
          "#${palette.base08}"
          "#${palette.base0B}"
          "#${palette.base0A}"
          "#${palette.base0D}"
          "#${palette.base0F}"
          "#${palette.base0C}"
          "#${palette.base06}"
        ];
        brights = [
          "#${palette.base00}"
          "#${palette.base09}"
          "#${palette.base02}"
          "#${palette.base03}"
          "#${palette.base04}"
          "#${palette.base0E}"
          "#${palette.base05}"
          "#${palette.base07}"
        ];

        cursor_bg = "#${palette.base04}";
        cursor_border = "#${palette.base04}";
        cursor_fg = "#${palette.base01}";
        selection_fg = "#${palette.base00}";
        selection_bg = "#${palette.base01}";
      };
    };
    extraConfig = /* lua */ ''
      local act = wezterm.action

      return {
        font_size = 12.0,
        color_scheme = "${colorscheme.slug}",
        color_scheme_dirs = { "${config.xdg.configHome}/wezterm/colors" },
        hide_tab_bar_if_only_one_tab = true,
        window_close_confirmation = "NeverPrompt",
        term = "wezterm",
        set_environment_variables = {
          -- Make the matching Nix terminfo visible on non-NixOS hosts.
          -- The empty trailing entry retains the system search paths.
          TERMINFO_DIRS = "${pkgs.wezterm.terminfo}/share/terminfo:",
        },
        default_prog = { "${pkgs.zsh}/bin/zsh" },
        front_end = "WebGpu",
        keys = {
          { key = "c", mods = "CTRL|SHIFT", action = act.CopyTo "Clipboard" },
          { key = "v", mods = "CTRL|SHIFT", action = act.PasteFrom "Clipboard" },
          { key = "Insert", mods = "CTRL", action = act.CopyTo "Clipboard" },
          { key = "Insert", mods = "SHIFT", action = act.PasteFrom "Clipboard" },
        },
        mouse_bindings = {
          -- Selection and every paste gesture use the desktop clipboard.
          -- Keep normal and Shift-clicked hyperlinks working.
          { event = { Up = { streak = 1, button = "Left" } }, mods = "NONE",
            action = act.CompleteSelectionOrOpenLinkAtMouseCursor "Clipboard" },
          { event = { Up = { streak = 1, button = "Left" } }, mods = "SHIFT",
            action = act.CompleteSelectionOrOpenLinkAtMouseCursor "Clipboard" },
          { event = { Up = { streak = 1, button = "Left" } }, mods = "ALT",
            action = act.CompleteSelection "Clipboard" },
          { event = { Up = { streak = 1, button = "Left" } }, mods = "ALT|SHIFT",
            action = act.CompleteSelection "Clipboard" },
          { event = { Up = { streak = 2, button = "Left" } }, mods = "NONE",
            action = act.CompleteSelection "Clipboard" },
          { event = { Up = { streak = 3, button = "Left" } }, mods = "NONE",
            action = act.CompleteSelection "Clipboard" },
          { event = { Down = { streak = 1, button = "Middle" } }, mods = "NONE",
            action = act.PasteFrom "Clipboard" },
          { event = { Down = { streak = 1, button = "Middle" } }, mods = "SHIFT",
            action = act.PasteFrom "Clipboard" },
        },
      }
    '';
  };
}
