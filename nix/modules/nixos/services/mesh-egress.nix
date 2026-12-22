# mesh-egress: all internet traffic out through a home machine, carried by
# the talos mesh (talos-config ADR-0055). For networks run by someone
# else: their router sees the mesh's encrypted flow and nothing more.
#
#   app → tun meshegress0 (sing-box) → talosmesh0 (irohup) → iroh
#       → the exit's irohup → 127.0.0.1:<port> (sing-box) → internet
#
# `serve` is the exit: a VLESS listener on loopback, reachable only
# through the mesh's any-port facet (forward.tcp = "127.0.0.1:*"), whose
# `admins` grant is the gate. VLESS because it carries UDP and is
# multiplexed: a mesh connection takes about 100 streams at once, and one
# browser can want more. It adds no encryption; iroh already did.
#
# The client is off until asked for: `mesh-egress on`. While on it fails
# closed: if the exit or the mesh is unreachable, nothing goes out. It
# does not start at boot, and it must be off to sign in to a captive
# portal.
#
# What stays outside the tunnel:
#   - irohup, by uid: it carries the tunnel, and a hole punch needs its
#     own UDP port on the real network.
#   - 198.18.0.0/15 and *.mesh.internal: irohup's tun, as always.
#   - the lookup of the hub's own hostname, which irohup needs before
#     there is a tunnel to resolve it through.
#   - VPN daemons that mark their sockets (tailscale, netbird).
# IPv6 is captured and refused: the exit has none. mDNS and LLMNR, which
# announce the hostname to the local network, are dropped while it is on.
{ lib, config, pkgs, ... }:
with lib;
let
  cfg = config.modules.nixos.services.mesh-egress;
  mesh = config.modules.nixos.services.talos-mesh;
  json = pkgs.formats.json { };
  sing-box = getExe pkgs.sing-box;
  # An identifier the protocol insists on, not a secret (see above).
  uuid = "6d657368-0000-4000-8000-656772657373";

  serverConfig = json.generate "mesh-egress-serve.json" {
    log.level = "warn";
    dns.servers = [{ tag = "local"; type = "local"; }];
    inbounds = [{
      type = "vless";
      listen = "127.0.0.1";
      listen_port = cfg.port;
      users = [{ inherit uuid; }];
      multiplex.enabled = true;
    }];
    outbounds = [{ type = "direct"; tag = "direct"; }];
    route = {
      default_domain_resolver = "local";
      final = "direct";
      # The internet only: not this host, its LAN or the mesh, which have
      # grants of their own.
      rules = [
        { action = "resolve"; }
        { ip_is_private = true; action = "reject"; }
        { ip_cidr = [ "198.18.0.0/15" "100.64.0.0/10" ]; action = "reject"; }
      ];
    };
  };

  clientConfig = json.generate "mesh-egress.json" {
    log.level = "warn";
    dns = {
      servers = [
        ({ tag = "exit"; detour = "exit"; } // cfg.dns)
        { tag = "mesh"; type = "udp"; server = "198.18.0.2"; bind_interface = "talosmesh0"; }
        { tag = "bootstrap"; type = "udp"; server = cfg.bootstrapDns; }
      ];
      rules = [
        { domain = [ (head (splitString ":" (removePrefix "https://" mesh.hub))) ]; server = "bootstrap"; }
        { domain_suffix = [ "mesh.internal" ]; server = "mesh"; }
      ];
      final = "exit";
      strategy = "ipv4_only";
    };
    inbounds = [{
      type = "tun";
      interface_name = "meshegress0";
      address = [ "172.31.255.1/30" "fd6d:6573:6865::1/126" ];
      mtu = 1400;
      auto_route = true;
      strict_route = true;
      stack = "gvisor";
      route_exclude_address = [ "198.18.0.0/15" ];
      # exclude_uid is added at start: the uid is allocated on the host.
    }];
    outbounds = [
      {
        type = "vless";
        tag = "exit";
        server = "${cfg.exit}.mesh.internal";
        server_port = cfg.port;
        inherit uuid;
        domain_resolver = "mesh";
        bind_interface = "talosmesh0";
        multiplex = { enabled = true; protocol = "h2mux"; max_connections = 4; min_streams = 16; };
      }
      { type = "direct"; tag = "direct"; }
    ];
    route = {
      auto_detect_interface = true;
      default_domain_resolver = "bootstrap";
      final = "exit";
      rules = [
        { port = 53; action = "hijack-dns"; }
        { ip_version = 6; action = "reject"; }
      ];
    };
  };

  # Multicast is link-local, so routing never brings it to the tunnel.
  quiet = pkgs.writeText "mesh-egress.nft" ''
    table inet mesh_egress {
      chain output {
        type filter hook output priority 0;
        udp dport { 5353, 5355 } oifname != { "lo", "meshegress0", "talosmesh0" } drop
      }
    }
  '';

  cli = pkgs.writeShellScriptBin "mesh-egress" ''
    case "''${1:-status}" in
      on) sudo systemctl start mesh-egress ;;
      off) sudo systemctl stop mesh-egress; exit ;;
      status) ;;
      *) echo "usage: mesh-egress [on|off|status]" >&2; exit 2 ;;
    esac
    echo "tunnel: $(systemctl is-active mesh-egress)"
    ip=$(${getExe pkgs.curl} -s4 --max-time 10 https://1.1.1.1/cdn-cgi/trace | sed -n 's/^ip=//p')
    echo "public address: ''${ip:-none (no way out)}"
  '';
in
{
  options.modules.nixos.services.mesh-egress = {
    enable = mkEnableOption "the `mesh-egress` client (installed, not started)";

    serve = mkEnableOption "being an exit for the owner's other devices";

    exit = mkOption {
      type = types.str;
      default = "nixos";
      description = "Mesh name of the device that serves the exit.";
    };

    port = mkOption {
      type = types.port;
      default = 18990;
      description = "Loopback port of the exit, on both sides.";
    };

    dns = mkOption {
      type = json.type;
      default = { type = "tls"; server = "1.1.1.1"; };
      description = "sing-box DNS server used for everything, asked from the exit.";
    };

    bootstrapDns = mkOption {
      type = types.str;
      default = "1.1.1.1";
      description = "Resolver asked in the clear for the hub's hostname, and nothing else.";
    };
  };

  config = mkMerge [
    (mkIf cfg.serve {
      assertions = [{
        assertion = mesh.enable && mesh.forward ? tcp;
        message = "mesh-egress.serve is reached through talos-mesh's any-port facet; set talos-mesh.forward.tcp.";
      }];
      systemd.services.mesh-egress-serve = {
        description = "mesh-egress: internet exit for mesh devices";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        serviceConfig = {
          ExecStart = "${sing-box} run -c ${serverConfig}";
          Restart = "always";
          RestartSec = "2s";
          DynamicUser = true;
          CapabilityBoundingSet = "";
          ProtectHome = true;
          ProtectSystem = "strict";
          PrivateDevices = true;
        };
      };
    })

    (mkIf cfg.enable {
      assertions = [{
        assertion = mesh.enable;
        message = "mesh-egress rides the talos mesh; enable modules.nixos.services.talos-mesh.";
      }];
      systemd.services.mesh-egress = {
        description = "mesh-egress: all traffic out through ${cfg.exit}";
        after = [ "talos-mesh.service" "systemd-resolved.service" ];
        # Not tied to talos-mesh: if that stops, traffic must stop too, not
        # fall back to the open network.
        path = [ config.systemd.package pkgs.iproute2 pkgs.nftables ];
        preStart = ''
          ${getExe pkgs.jq} --argjson uid "$(id -u ${mesh.user})" \
            '.inbounds[0].exclude_uid = [$uid]' ${clientConfig} > "$RUNTIME_DIRECTORY/config.json"
          nft delete table inet mesh_egress 2>/dev/null || true
          nft -f ${quiet}
        '';
        postStop = "nft delete table inet mesh_egress 2>/dev/null || true";
        serviceConfig = {
          ExecStart = "${sing-box} run -c /run/mesh-egress/config.json";
          Restart = "always";
          RestartSec = "1s";
          RuntimeDirectory = "mesh-egress";
          StateDirectory = "mesh-egress";
          WorkingDirectory = "/var/lib/mesh-egress";
          CapabilityBoundingSet = [ "CAP_NET_ADMIN" "CAP_NET_RAW" "CAP_NET_BIND_SERVICE" ];
          ProtectHome = true;
          ProtectSystem = "strict";
        };
      };
      environment.systemPackages = [ cli ];
    })
  ];
}
