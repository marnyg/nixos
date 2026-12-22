{ pkgs, lib, config, inputs, ... }:
with lib;
let
  cfg = config.modules.my.rex;

  # tkmp has no flake of its own, so it is built here from the pinned source.
  tkmp = pkgs.rustPlatform.buildRustPackage {
    pname = "tkmp";
    version = "0.1.0-unstable-${inputs.tkmp.lastModifiedDate}";
    src = inputs.tkmp;
    cargoLock.lockFile = "${inputs.tkmp}/Cargo.lock";
    meta.mainProgram = "tkmp";
  };

  # Nor has rexboard. It reaches Rex only through the `rex` on PATH.
  rexboard = pkgs.rustPlatform.buildRustPackage {
    pname = "rexboard";
    version = (importTOML "${inputs.rexboard}/Cargo.toml").package.version;
    src = inputs.rexboard;
    cargoLock.lockFile = "${inputs.rexboard}/Cargo.lock";
    # Three of its tests need what the build sandbox lacks: python3 for the
    # example extensions, and the network for install.sh.
    doCheck = false;
    meta.mainProgram = "rexboard";
  };
in
{
  # Upstream home-manager module from the Rex flake. It only declares
  # programs.rex / services.rex; nothing is installed until enabled below.
  imports = [ inputs.rex.homeManagerModules.default ];

  options.modules.my.rex = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Enable Rex (superlogical's multiplexer) via the upstream
        home-manager module: the `rex` command, its `xterm-rex` terminfo
        entry in `~/.terminfo`, the ssh guard, and (on Linux) a personal
        server as the systemd user service `rex`.

        The server only listens on its per-user unix socket. A
        home-manager switch never restarts it (that would end every
        session); run `systemctl --user restart rex` after an update.

        Also writes `~/.config/rex/init.lua` from `./rex/init.lua` (key
        bindings, shared by every host). Run `rex config reload`, or press
        ctrl+b r, after a switch that changes it.

        Two plugins come with it, pinned as flake inputs: rex-fzf-url
        (ctrl+b u: pick a URL from the pane's scrollback) and tkmp
        (ctrl+b m: preview the markdown file nearest the cursor; also the
        `tkmp` command). `nix flake update rex-fzf-url tkmp` updates them.

        On macOS the Rex app ships the `rex` command and runs the server,
        so nothing but the configuration (and neorex) is installed there.
      '';
    };

    neorex.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install neorex, the Rex-native Neovim frontend: one background
        Neovim whose windows are Rex panes. It runs the `nvim` on PATH
        (modules.my.nixvim). Pane navigation between its windows and other
        panes is ctrl+h/j/k/l: see `./rex/init.lua` for Rex's half and
        "Rex pane navigation" in projects/nixvim/nixvim.nix for Neovim's.
      '';
    };

    rexboard.enable = mkOption {
      type = types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux;
      defaultText = literalExpression "pkgs.stdenv.hostPlatform.isLinux";
      description = ''
        Install rexboard (github:vanducng/rexboard), the attention board for
        the agent panes on every Rex host. `./rex/init.lua` opens it in a
        floating pane on ctrl+b b. It is pinned as a flake input and built
        here; `nix flake update rexboard` updates it.

        Off by default on macOS, where it is installed outside nix.
      '';
    };
  };

  config = mkIf cfg.enable {
    programs.rex.enable = true;

    # The Rex app on macOS brings its own `rex` (in $REX_BIN_DIR) and keeps
    # it in step with the server it runs, so no package is installed there.
    # Upstream then leaves the terminfo entry and the ssh guard alone too.
    programs.rex.package = mkIf pkgs.stdenv.hostPlatform.isDarwin (mkDefault null);

    # Key bindings, linked to ~/.config/rex/init.lua.
    programs.rex.config = ./rex/init.lua;

    # Where init.lua finds its plugins and the programs they run. Full paths:
    # tkmp.lua starts tkmp directly (shell = "none"), not through the login
    # shell and its PATH.
    xdg.configFile."rex/nix.lua".text = ''
      -- Written by home-manager (modules.my.rex) for init.lua.
      return {
        rex_fzf_url = "${inputs.rex-fzf-url}",
        fzf = "${getExe pkgs.fzf}",
        tkmp_lua = "${inputs.tkmp}/rex/tkmp.lua",
        tkmp = "${getExe tkmp}",
      }
    '';

    home.packages = [ tkmp ]
      ++ optional cfg.neorex.enable
      inputs.neorex.packages.${pkgs.stdenv.hostPlatform.system}.default
      ++ optional cfg.rexboard.enable rexboard;

    # Long-running personal server. Linux only: upstream asserts on macOS,
    # where the Rex app runs the server.
    services.rex.enable = pkgs.stdenv.hostPlatform.isLinux;

    # The ssh guard stops ssh from sending TERM=xterm-rex to hosts that
    # lack the entry. Upstream installs it through programs.ssh.includes,
    # which only takes effect when home-manager writes ~/.ssh/config, so
    # that is turned on here, without home-manager's default `Host *` block.
    # Only where the guard is installed: with no package (macOS) there is
    # no guard, and ~/.ssh/config stays unmanaged.
    programs.ssh = mkIf config.programs.rex.sshGuard {
      enable = mkDefault true;
      enableDefaultConfig = mkDefault false;
    };
  };
}
