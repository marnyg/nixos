# Mac host-specific configuration
# This file contains only host-specific settings
# Common Darwin settings are in the profile modules
{ pkgs, lib, self, inputs, ... }:
{
  # Use the workstation profile
  imports = [ self.darwinModules.profile-workstation ];
  nix.enable = false;

  # Tailscale off on this machine: the talos mesh (services.talos-mesh
  # below) is this host's remote-access path. The workstation profile
  # enables tailscale with mkDefault, hence the force.
  services.tailscale.enable = lib.mkForce false;

  # Host identification
  networking.hostName = "marius-mac";
  networking.computerName = "Marius's MacBook";
  networking.localHostName = "marius-mac";

  # Host-specific overrides
  modules.darwin = {
    # Custom workspace configuration for this machine
    # Monitor patterns use fallback chains: first match wins, falls back to
    # main/secondary when a specific display isn't connected (e.g. undocked).
    windowManagement.workspaces = [
      { number = 1; label = "code"; monitor = [ "Odyssey G70B" "main" ]; apps = [ "Visual Studio Code" "Ghostty" "Xcode" ]; }
      { number = 2; label = "web"; monitor = [ "Odyssey G70B" "main" ]; apps = [ "Arc" "Safari" "Firefox" ]; }
      { number = 3; label = "todo"; monitor = [ "Odyssey G70B" "main" ]; apps = [ "Reminder" "Mail" "Calendar" ]; }
      { number = 4; label = "utils"; monitor = [ "VG272" "secondary" ]; apps = [ "Spotify" "Music" "Finder" ]; }
      { number = 5; label = "chat"; monitor = [ "VG272" "secondary" ]; apps = [ "Slack" "Signal" "Messages" "Discord" "Microsoft Teams" "Microsoft Outlook" ]; }
    ];

    # Second NetBird daemon so the work mesh and the home mesh (default
    # daemon, api.vpn.marnyg.xyz) are up simultaneously. Driven with
    # `netbird-swone up|down|status`.
    services.netbird.instances.swone = {
      managementUrl = "https://vpn.swonefinops.com";
      interfaceName = "utun101";
      wireguardPort = 51821;
    };

    # Mesh v3 desktop presentation: utun + 198.18/15 + split DNS for
    # *.mesh.internal, so talosctl/kubectl reach cp1 by name over iroh.
    services.talos-mesh = {
      enable = true;
      package = inputs.talos-config.packages.${pkgs.stdenv.hostPlatform.system}.config-server-bin;
      # Serve the local sshd (Remote Login) as the ssh facet (talos-config
      # ADR-0038): `ssh marius-mac.mesh.internal` from an admin device.
      forward.ssh = "127.0.0.1:22";
      # Every TCP port on this machine's loopback (talos-config ADR-0050):
      # `marius-mac.mesh.internal:<port>` from any admins device. That
      # includes services that listen on 127.0.0.1 alone and trust local
      # callers; the mesh grant is their only gate.
      forward.tcp = "127.0.0.1:*";
      # Reach nixos and beelink without the fly relay when the network
      # allows it (talos-config ADR-0055).
      direct = true;
    };

    # Key remapping
    services.karabiner = {
      enable = true;

      rules =
        let
          # Terminal apps where Ctrl+C must stay as SIGINT
          terminalApps = [
            "^com\\.mitchellh\\.ghostty"
            "^com\\.apple\\.Terminal"
            "^com\\.googlecode\\.iterm2"
            # Rex: also keeps ctrl+l for pane navigation (modules.my.rex)
            "^com\\.superlogical\\.rex"
          ];
          # Remap Ctrl to Cmd for a key, excluding terminals
          ctrlToCmd = key: {
            type = "basic";
            conditions = [{ type = "frontmost_application_unless"; bundle_identifiers = terminalApps; }];
            from = { key_code = key; modifiers.mandatory = [ "control" ]; };
            to = [{ key_code = key; modifiers = [ "command" ]; }];
          };
        in
        [
          {
            description = "Ctrl+C/V/X/A/Z to Cmd+C/V/X/A/Z (except terminals)";
            manipulators = map ctrlToCmd [ "c" "v" "x" "a" "z" "t" "w" "n" "f" "s" "l" "r" "p" ];
          }
        ];
    };
  };

  # Casks for this machine. `homebrew.enable` is turned on transitively by
  # the karabiner module.
  # tigervnc: strict RFB client. macOS Screen Sharing.app does not
  # complete a proper RFB handshake against wayvnc, so a real VNC viewer is
  # required. (Cask was renamed from tigervnc-viewer.)
  homebrew.casks = [
    "tigervnc"
    "spotify"
  ];

  # User shell preference (overrides profile default)
  users.users.mariusnygard.shell = pkgs.fish;

  # Who may log in over ssh (sshd's gate; the mesh's is the ssh facet
  # grant, talos-config ADR-0038): mar@nixos, via
  # `ssh mariusnygard@marius-mac.mesh.internal`. Rendered to
  # /etc/ssh/nix_authorized_keys.d/mariusnygard (AuthorizedKeysCommand).
  users.users.mariusnygard.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBQT5jLp3sX+tWW3OkxhOoKErVaDMfh/fuP+snI9L7Zz mar@nixos"
  ];
}
