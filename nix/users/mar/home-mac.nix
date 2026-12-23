# Home-manager configuration for user 'mar' on macOS
{ pkgs, inputs, ... }:
{
  # Import base configuration and Mac profile
  imports = [
    inputs.agenix.homeManagerModules.default
    ../../modules/home/profiles/mac.nix
  ];

  # macOS-specific home directory
  home.homeDirectory = "/Users/mariusnygard";
  home.stateVersion = "23.11";
  home.packages = [ pkgs.taskwarrior3 pkgs.taskwarrior-tui pkgs.uv ];

  # Enable secrets management
  modules.my.secrets.enable = true;

  # Host-specific overrides (if any)
  # These override the profile defaults
  modules.my = {
    # Rex app (installed outside nix): key bindings + neorex.
    rex.enable = true;

    # Entra sign-in in Ladybird with this Mac's Intune / Platform SSO device
    # registration (extension + native host, overlays/ladybird-entra-sso).
    # Off: Company Portal's SSO extension only hands sign-in cookies to
    # callers signed by a Team ID on its built-in list (Microsoft, Mozilla,
    # Google, ...), and refuses our ad-hoc signed host ("the teamId  is not
    # allowed"). Worth another try only if Microsoft lists Ladybird, or IT
    # can allow-list a Developer-ID-signed host.
    ladybird.entraSso.enable = false;

    # Ovis over the mesh without a pairing code: mesh membership (admins, via
    # this Mac's services.talos-mesh forward.tcp = "127.0.0.1:*") is the
    # sign-in. Opened as http://marius-mac.mesh.internal:7318 from another
    # admin device; 7317 stays the token-gated server itself. macOS uses a
    # launchd agent where the desktop uses a systemd user service.
    herdr.ovisMeshProxy = {
      enable = true;
      hostNames = [ "marius-mac.mesh.internal" ];
    };
  };
}
