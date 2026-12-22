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
  };
}
