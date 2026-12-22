{
  description = "NixOS configuration";

  inputs = {

    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";
    agenix.url = "github:ryantm/agenix";
    home-manager.url = "github:nix-community/home-manager/master";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    nur.url = "github:nix-community/NUR";
    nixos-wsl.url = "github:nix-community/NixOS-WSL/main";

    treefmt-nix.url = "github:numtide/treefmt-nix";
    agenix-shell.url = "github:aciceri/agenix-shell";
    mk-shell-bin.url = "github:rrbutani/nix-mk-shell-bin";

    nix2container.url = "github:nlewo/nix2container";
    nix2container.inputs = { nixpkgs.follows = "nixpkgs"; };

    nixvim.url = "github:nix-community/nixvim";
    nixvim.inputs.nixpkgs.follows = "nixpkgs";

    microvm.url = "github:astro/microvm.nix";
    microvm.inputs.nixpkgs.follows = "nixpkgs";

    darwin.url = "github:lnl7/nix-darwin/master";
    darwin.inputs.nixpkgs.follows = "nixpkgs";
    mac-app-util.url = "github:hraban/mac-app-util";

    mcphub-nvim.url = "github:ravitemer/mcphub.nvim";
    mcphub.url = "github:ravitemer/mcp-hub";

    # Mesh v3 desktop daemon (irohup) for the mac. Own nixpkgs on purpose:
    # it builds iroh-ffi (Rust) and needs buildGo126Module; its pin is the
    # one known to build.
    talos-config.url = "github:marnyg/talos-config";

    # Rex Rune: unofficial native Linux client for Rex (Rust, built from
    # source). Own nixpkgs on purpose: upstream says its build needs a newer
    # Rust and Zig than a system pin may have. Follows master; `nix flake
    # update rex-rune` moves to the newest commit.
    rex-rune.url = "github:shuv1337/rex-rune";

    # Rex (superlogical's multiplexer): prebuilt, unfree binary flake. Preview
    # channel because no stable release exists yet (stable.tar.gz is a 404).
    # flake.lock pins the immutable per-release URL; `nix flake update rex`
    # moves to the newest preview.
    rex.url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
    rex.inputs.nixpkgs.follows = "nixpkgs";

    # neorex: Rex-native Neovim frontend (Zig, built from source). Installed
    # by modules.my.rex. Its zig-overlay input only feeds its dev shell.
    neorex.url = "github:alexrlocke/neorex";
    neorex.inputs.nixpkgs.follows = "nixpkgs";

    # Rex plugins, pinned as plain sources and loaded from the store by
    # modules.my.rex (rex/init.lua); nothing is cloned into ~/.config/rex.
    # rex-fzf-url: pick a URL from a pane's scrollback with fzf.
    rex-fzf-url.url = "github:devert/rex-fzf-url";
    rex-fzf-url.flake = false;
    # tkmp: live markdown previewer (Rust, built by modules.my.rex) and the
    # Lua that opens it from Rex, rex/tkmp.lua.
    tkmp.url = "github:tfcace/tkmp";
    tkmp.flake = false;
    # rexboard: attention board for the agent panes on every Rex host (Rust,
    # built by modules.my.rex). rex/init.lua opens it on ctrl+b b.
    rexboard.url = "github:vanducng/rexboard";
    rexboard.flake = false;

  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        # Import the reorganized configuration structure
        ./nix
      ];
    };
}
