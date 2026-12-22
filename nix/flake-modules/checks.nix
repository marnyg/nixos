# NixOS VM tests: nix build .#checks.x86_64-linux.<name>
{ inputs, lib, ... }:
{
  perSystem = { system, ... }: lib.optionalAttrs (system == "x86_64-linux") {
    checks.mesh-egress = import ../tests/mesh-egress.nix {
      pkgs = inputs.nixpkgs.legacyPackages.${system};
      module = ../modules/nixos/services/mesh-egress.nix;
    };
  };
}
