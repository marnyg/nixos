# Beelink mini PC (Ryzen 7 255 / Radeon 780M) — a desktop-like host.
# Mirrors hosts/desktop minus the hardware-specific parts (NVIDIA, MT7922
# WiFi workarounds, scratch-disk mounts, PXE firewall ports) and minus
# Steam and Syncthing.
{ inputs, pkgs, ... }:

{
  imports = [
    ./hardware.nix
    ../../modules/nixos/profiles/desktop.nix
    ../../modules/nixos/core/nix-network-settings.nix
  ];

  networking.hostName = "beelink";

  # Enable enhanced network timeout settings
  modules.my.nixNetworkSettings.enable = true;

  system.stateVersion = "26.11";

  environment.systemPackages = with pkgs; [
    slack
    prusa-slicer
    cifs-utils # mount.cifs for the nas1 share below
    # The upstream release the default overlay pins (nix/overlays/ladybird),
    # compiled here: about 20 minutes per new pin. Not programs.ladybird,
    # which also turns on fonts.fontDir and with it a local xwayland build;
    # this release finds its fonts through fontconfig.
    ladybird
  ];

  # nas1's `transfer` SMB share, same as on the desktop host (talos-config
  # k8s/apps/files: the samba pod with hostPort 445 on nas1, user `mar`).
  # An automount so a down nas1 never blocks boot — the mount happens on
  # first access and drops after 10 min idle.
  # Credentials live outside the store and the repo:
  #   /etc/nixos/smb-transfer.cred  (root:root 0600)
  #     username=mar
  #     password=<ACCOUNT_mar from the files/samba-users secret>
  fileSystems."/home/mar/disks/nas1-transfer" = {
    device = "//10.0.0.74/transfer";
    fsType = "cifs";
    options = [
      "credentials=/etc/nixos/smb-transfer.cred"
      "vers=3.1.1"
      "uid=1000"
      "gid=100"
      "file_mode=0664"
      "dir_mode=0775"
      "noauto"
      "x-systemd.automount"
      "x-systemd.idle-timeout=600"
      "x-systemd.device-timeout=5s"
      "x-systemd.mount-timeout=10s"
      "_netdev"
      "nofail"
    ];
  };

  # Keep ~/disks owned by mar; otherwise systemd creates the automount's
  # parent directory as root.
  systemd.tmpfiles.rules = [ "d /home/mar/disks 0755 mar users -" ];

  # Kernel modules needed for Docker/Dagger networking
  boot.kernelModules = [ "iptable_nat" "iptable_mangle" "iptable_filter" ];

  # Kernel sysctl parameters for Firefox memory mapping limits
  boot.kernel.sysctl = {
    "vm.max_map_count" = 1048576; # Increased from default 65530 for Firefox
    "vm.vfs_cache_pressure" = 300; # More aggressive cache reclaim
    "vm.page-cluster" = 0; # Disable readahead for swap
  };

  services.udev.extraRules = ''
    # ZSA keyboard DFU flashing
    SUBSYSTEMS=="usb", ATTRS{idVendor}=="0483", ATTRS{idProduct}=="df11", MODE:="0666"
    SUBSYSTEMS=="usb", ATTRS{idVendor}=="3297", ATTRS{idProduct}=="0791", MODE:="0666"
  '';

  # Delegate cgroup controllers for rootless containers (k3s, podman)
  systemd.services."user@".serviceConfig.Delegate = "cpuset cpu io memory pids";

  # Docker configuration for Dagger support
  virtualisation.docker = {
    enable = true;
    extraOptions = "--iptables=true";
    daemon.settings.features.buildkit = true;
  };

  # Remote desktop (wayvnc) reachable only over the tailnet. The service
  # binds 0.0.0.0, so this interface scoping is what keeps VNC off the LAN.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 5900 ];

  # Second NetBird client so the work mesh and the home mesh (default
  # client, wt0) are up simultaneously. Driven with
  # `netbird-swone up|down|status`; needs one interactive SSO login.
  modules.nixos.services.netbird.instances.swone = {
    managementUrl = "https://vpn.swonefinops.com";
    wireguardPort = 51821;
  };

  # Mesh v3 desktop presentation: tun + 198.18/15 + split DNS for
  # *.mesh.internal (the forge at git.gw.mesh.internal, the cache, cp1).
  # Enroll once: `talos-mesh-enroll`, then `sudo systemctl start talos-mesh`.
  modules.nixos.services.talos-mesh = {
    enable = true;
    package = inputs.talos-config.packages.${pkgs.stdenv.hostPlatform.system}.config-server-bin;
    # Serve the local sshd as the ssh facet (talos-config ADR-0038):
    # `ssh beelink.mesh.internal` from an admin device.
    forward.ssh = "127.0.0.1:22";
    direct = true;
    # The daemon's device root (ADR-0033), copied out of
    # /var/lib/talos-mesh/beelink.iroh/tls/ca.crt: https://*.gw.mesh.internal.
    caCert = ./talos-mesh-ca.crt;
  };

  # `mesh-egress on`: all internet traffic out through the desktop at home.
  modules.nixos.services.mesh-egress.enable = true;

  # Admin access from the desktop (mar@nixos), in addition to the keys in
  # users/mar/system.nix.
  users.users.mar.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBQT5jLp3sX+tWW3OkxhOoKErVaDMfh/fuP+snI9L7Zz mar@desktop"
  ];

  # Keep mar's user services running with no login session, from boot: the
  # Rex server (modules.my.rex) and its sessions then outlive a logout.
  users.users.mar.linger = true;

  # User configuration
  my.users.mar = {
    enable = true;
    enableHome = true;
    profiles = [ "developer" "desktop" ];

    extraHomeModules = [
      {
        # Module overrides specific to this host
        modules.my.sharedDefaults.enable = true;
        modules.my.nixvim.enable = true;
        modules.my.git.enable = true;
        modules.my.fish.enable = true;
        modules.my.direnv.enable = true;
        modules.my.zellij.enable = false;
        modules.my.tmux.enable = true;
        # Rex server as the `rex` user service, plus the Rex Rune client
        # (which attaches to it by default; the desktop's is a saved host).
        modules.my.rex.enable = true;
        modules.my.rex-rune.enable = true;
        modules.my.firefox.enable = true;
        # Firefox keeps its own NSS store; trust the mesh device root there.
        programs.firefox.policies.Certificates.Install = [ "${./talos-mesh-ca.crt}" ];
        modules.my.qutebrowser.enable = true;
        modules.my.autorandr.enable = false;
        modules.my.bspwm.enable = false;
        modules.my.xmonad.enable = false;
        modules.my.hyprland.enable = true;
        modules.my.wayvnc.enable = true;
        modules.my.dunst.enable = false;
        modules.my.waybar.enable = false;
        modules.my.quickshell.enable = true;
        modules.my.kitty.enable = false;
        modules.my.ghostty.enable = true;
        modules.my.newsboat.enable = false;
        modules.my.spotifyd.enable = false;
        modules.my.other.enable = false;
        modules.my.myPackages.enable = true;
        modules.my.cloneDefaultRepos.enable = true;

        programs.yazi.enable = true;
      }
    ];
  };
}
