{ pkgs, lib, config, inputs, ... }:
with lib;
let
  cfg = config.modules.my.rex-rune;
in
{
  options.modules.my.rex-rune = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Install Rex Rune, the unofficial native desktop client for Rex
        (github:shuv1337/rex-rune): the `rex-rune` command, its desktop
        entry and icons, and the `rex-probe` diagnostic binaries.

        It is only a client. It attaches to a Rex server that is already
        running (modules.my.rex on this or another host, reached over a
        unix socket, HTTPS or `ssh://`) and never starts or stops one.
        Hosts are added in the app and kept in its own `workspace.json`.

        Linux only: upstream's flake has no macOS package. Needs a working
        Vulkan driver.
      '';
    };
  };

  config = mkIf cfg.enable {
    home.packages = [
      inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.default
    ];

    # Chrome palette matching herdr's default `catppuccin` theme (herdr
    # src/app/state.rs) as it looks inside Ghostty: herdr leaves its sidebar
    # and panes on the terminal background, which is ghostty.nix's
    # `catppuccin-mocha` theme (Macchiato ground, #24273a). Pick it in
    # Settings → Interface → Appearance as "Herdr" (`custom:herdr`). The
    # terminal colours come from that same Ghostty theme file
    # (terminal_theme = "named:catppuccin-mocha"), not from here.
    xdg.configFile."rex-rune/themes/herdr.toml".text = ''
      name = "Herdr"
      appearance = "dark"
      ground = "#24273a"
      card = "#24273a"
      sidebar = "#24273a"
      popover = "#181825"
      ink = "#cdd6f4"
      muted = "#a6adc8"
      accent = "#89b4fa"
      accent2 = "#cba6f7"
      live = "#a6e3a1"
      warning = "#f9e2af"
      danger = "#f38ba8"
      on_accent = "#1e1e2e"
      terminal_selection = "#3a3e53"
      border_subtle = "#313244"
      border_strong = "#45475a"
      surface_raised = "#1e1e2e"
    '';
  };
}
