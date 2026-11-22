# Desktop system profile
# Contains common settings for desktop systems
{ lib, pkgs, inputs, ... }:

{
  imports = [
    # Import hardware profiles
    ../hardware/audio.nix
    ../hardware/bluetooth.nix
    ../hardware/nvidia.nix
  ];

  # Core modules - these define what a desktop system IS
  modules.my = {
    defaults.enable = true;
    secrets.enable = true;
    nixSettings.enable = true;
  };

  # Hardware profiles for desktop
  hardware.profiles = {
    # Audio is essential for desktop
    audio = {
      enable = true;
      backend = lib.mkDefault "pipewire"; # Pipewire is sensible default but can be changed
      support32Bit = lib.mkDefault true; # Gaming support, but can be disabled
    };

    # Bluetooth is expected on modern desktops but can be disabled
    bluetooth = {
      enable = lib.mkDefault true;
      powerOnBoot = lib.mkDefault true;
    };
  };

  # CORE: Essential desktop configuration

  # Boot configuration (UEFI is standard for modern desktops)
  boot.loader = {
    systemd-boot.enable = true;
    # Cap the number of generations systemd-boot copies to the ESP. The /boot
    # partition here is only ~512MiB, and each generation ships a kernel +
    # initrd (~30-50 MiB combined). Without a limit, ~10 generations are
    # enough to fill it and break the next rebuild with ENOSPC during
    # bootloader install. Keep enough to roll back a few rebuilds, no more.
    systemd-boot.configurationLimit = 10;
    efi.canTouchEfiVariables = true;
  };

  # Graphics are essential for desktop
  hardware.graphics = {
    enable = true;
    enable32Bit = lib.mkDefault true; # For compatibility, but can be disabled
  };

  # X server is essential for desktop (even for Wayland compatibility)
  services.xserver = {
    enable = true;
    xkb = {
      layout = lib.mkDefault "us";
      options = lib.mkDefault "caps:escape";
    };
    autoRepeatDelay = lib.mkDefault 200;
    autoRepeatInterval = lib.mkDefault 20;
  };

  # Console should use X keyboard config
  console.useXkbConfig = true;

  # Display manager - essential for desktop
  services.greetd = {
    enable = true;
    settings.default_session.command = lib.mkDefault
      "${pkgs.tuigreet}/bin/tuigreet --time --asterisks --user-menu --cmd Hyprland";
  };

  environment.etc."greetd/environments".text = lib.mkDefault ''
    Hyprland
    sway
  '';

  # Window managers - at least one needed, but choice is flexible
  programs.hyprland.enable = lib.mkDefault true;
  programs.sway.enable = lib.mkDefault true;

  # XDG portals for Wayland - essential for modern desktop
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  # Security - essential for desktop
  security.polkit.enable = true;

  # Auto-unlock gnome-keyring at greetd login using the login password
  services.gnome.gnome-keyring.enable = true;
  security.pam.services.greetd.enableGnomeKeyring = true;

  # YubiKey FIDO2/U2F for sudo (touch fingerprint instead of password)
  security.pam.u2f = {
    enable = true;
    control = "sufficient";
    settings.cue = true;
  };

  services.udev.packages = [ pkgs.yubikey-personalization ];

  # Systemd service for polkit authentication
  systemd.user.services.polkit-gnome-authentication-agent-1 = {
    description = "polkit-gnome-authentication-agent-1";
    wantedBy = [ "graphical-session.target" ];
    wants = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
      Restart = "on-failure";
      RestartSec = 1;
      TimeoutStopSec = 10;
    };
  };

  # Network manager - essential for desktop GUI network management
  networking.networkmanager.enable = true;

  # NetworkManager-wait-online blocks network-online.target on *all* managed
  # connections coming up, which on a desktop with optional Ethernet ports
  # (unplugged NICs, USB Ethernet dongles) routinely stalls boot for ~30s and
  # then fails anyway. Nothing on this profile genuinely needs the network
  # synchronously at boot — Docker/libvirt/Tailscale all start fine without it
  # and (re)connect on their own. Disable to remove it from the critical path.
  systemd.services.NetworkManager-wait-online.enable = false;

  # OPTIONAL: Common services that are helpful but not essential
  services.openssh.enable = lib.mkDefault true;
  services.tailscale.enable = lib.mkDefault true;
  services.netbird.enable = true;
  services.resolved.enable = true;
  networking.firewall.trustedInterfaces = [ "wt0" ];

  # Locale settings - sensible defaults
  time.timeZone = lib.mkDefault "Europe/Oslo";
  i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";

  # Virtualization - helpful for developers but not essential
  virtualisation = {
    docker.enable = lib.mkDefault true;
    libvirtd.enable = lib.mkDefault true;
    containerd.enable = lib.mkDefault true;
    podman = {
      enable = lib.mkDefault true;
      defaultNetwork.settings.dns_enabled = lib.mkDefault true;
    };
    containers.containersConf.settings.engine.service_timeout = lib.mkDefault 0;
  };

  # Common programs - mix of essential and optional
  programs = {
    gnupg.agent = {
      enable = true; # Security is essential
      enableSSHSupport = lib.mkDefault true;
    };
    dconf.enable = true; # Essential for GTK apps
    nix-ld = {
      enable = lib.mkDefault true;
      # libglvnd provides libGL.so.1, which the bundled Linux launchers of
      # the Ren'Py games on the nas1 share link against. Without it nix-ld
      # cannot resolve libGL when running those unpatched binaries.
      # NB: must be normal priority, not mkDefault — mergeDefinitions/filterOverrides
      # keeps only the lowest-priority definitions, so mkDefault would be dropped
      # in favour of the nix-ld module's own (priority-100) library list.
      libraries = with pkgs; [ libglvnd ];
    };
  };

  # Fonts - essential for desktop
  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
    liberation_ttf
    fira-code
    fira-code-symbols
    dina-font
    proggyfonts
  ];

  # Common desktop packages - essential GUI tools
  environment.systemPackages = with pkgs; [
    git
    tmux
    bottom
    hyprland
    firefox
    pavucontrol
    networkmanagerapplet
    pam_u2f # for pamu2fcfg (YubiKey U2F registration)
  ] ++ lib.optionals (inputs ? agenix) [
    inputs.agenix.packages.x86_64-linux.default
  ];

  # Enable Wayland support for Electron apps
  environment.sessionVariables.NIXOS_OZONE_WL = "1";

  # Home Manager settings
  home-manager.backupFileExtension = lib.mkDefault "backup";

  # Printing support - optional but commonly needed
  services.printing.enable = lib.mkDefault true;
  services.avahi = {
    enable = lib.mkDefault true;
    nssmdns4 = lib.mkDefault true;
  };

  # Power management - essential for desktop
  services.upower.enable = true;

  # Default General MIDI SoundFont for Wine's DirectMusic.
  #
  # Wine's dmloader looks for a host SoundFont at
  # /usr/share/sounds/sf2/default-GM.sf2 (dlls/dmloader/loader.c,
  # system_default_gm_paths[]); only if that is absent does it fall back to a
  # missing C:\windows\system32\drivers\gm.dls. Without any default collection
  # dmsynth has no instruments, and Wolf RPG Editor titles (An Obedient
  # Childhood Friend) spend 30-60 s reaching their title screen. Nixpkgs has no
  # Microsoft/Roland gm.dls, but it does ship GM SoundFonts, so point Wine at
  # FluidR3 (already in the closure via lutris). Ignore the
  # "dmusic:wave_create_from_soundfont Stereo sample not supported" fixmes.
  systemd.tmpfiles.rules = [
    "L+ /usr/share/sounds/sf2/default-GM.sf2 - - - - ${pkgs.soundfont-fluid}/share/soundfonts/FluidR3_GM2-2.sf2"
  ];
}
