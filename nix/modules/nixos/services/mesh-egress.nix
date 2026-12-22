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
# Two layers. Routing brings traffic to the tunnel; a firewall table
# refuses whatever would leave a physical interface anyway. Routing alone
# is not enough: IPv6 connections opened before the tunnel stay on the
# route they had (seen 2026-12-22, Firefox). The table outlives a crash of
# sing-box, so a restart is not a leak; `mesh-egress off` removes it.
#
# What stays outside the tunnel:
#   - irohup, by uid: it carries the tunnel, and a hole punch needs its
#     own UDP port on the real network.
#   - 198.18.0.0/15 and *.mesh.internal: irohup's tun, as always.
#   - the lookup of the hub's own hostname, which irohup needs before
#     there is a tunnel to resolve it through.
#   - VPN daemons that mark their sockets (tailscale, netbird).
#   - DHCP and IPv6 neighbour discovery, to stay on the network at all.
# IPv6 is captured and refused: the exit has none. The local network,
# mDNS and LLMNR included, is out of reach while it is on.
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

  exitVia = tag: {
    type = "vless";
    inherit tag uuid;
    server = "${cfg.exit}.mesh.internal";
    server_port = cfg.port;
    domain_resolver = "mesh";
    bind_interface = "talosmesh0";
  };

  clientConfig = json.generate "mesh-egress.json" {
    log.level = "warn";
    dns = {
      servers = [
        ({ tag = "exit"; detour = "exit-dns"; } // cfg.dns)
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
    # Flows sharing a connection queue behind each other: on a slow network
    # a download holds seconds of data. So names get a connection of their
    # own, and flows share one only when 64 are open.
    outbounds = [
      (exitVia "exit" // {
        multiplex = { enabled = true; protocol = "h2mux"; max_connections = 64; min_streams = 1; };
      })
      (exitVia "exit-dns")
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

  # Physical interfaces have no kind; everything virtual (the two tuns,
  # other VPNs, containers) does, and what it carries comes back through
  # here as the packets of whoever carries it.
  guard = pkgs.writeText "mesh-egress.nft" ''
    table inet mesh_egress {
      chain output {
        type filter hook output priority 0;
        oif lo accept
        meta oifkind { "tun", "wireguard", "bridge", "veth" } accept
        meta skuid "${mesh.user}" accept
        meta mark & 0x00ff0000 == 0x00080000 accept comment "tailscale"
        meta mark & 0xffffff00 == 0x0001bd00 accept comment "netbird"
        meta skuid 0 ip daddr ${cfg.bootstrapDns} udp dport 53 accept
        udp dport { 67, 547 } accept
        icmpv6 type { nd-router-solicit, nd-neighbor-solicit, nd-neighbor-advert, mld2-listener-report } accept
        udp dport { 5353, 5355 } drop
        meta l4proto tcp reject with tcp reset
        reject
      }
    }
  '';

  cli = pkgs.writeShellScriptBin "mesh-egress" ''
    case "''${1:-status}" in
      on)
        sudo systemctl start mesh-egress || exit
        # Until the tunnel is up the guard refuses everything, at once.
        tries=15
        ;;
      off)
        sudo systemctl stop mesh-egress
        # Left behind on purpose if sing-box had crashed.
        sudo ${getExe pkgs.nftables} delete table inet mesh_egress 2>/dev/null
        exit 0
        ;;
      status) ;;
      *) echo "usage: mesh-egress [on|off|status]" >&2; exit 2 ;;
    esac
    echo "tunnel: $(systemctl is-active mesh-egress)"
    for _ in $(seq "''${tries:-1}"); do
      ip=$(${getExe pkgs.curl} -s4 --max-time 5 https://1.1.1.1/cdn-cgi/trace | sed -n 's/^ip=//p')
      [ -n "$ip" ] && break
      sleep 1
    done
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
      default = { type = "https"; server = "1.1.1.1"; };
      description = ''
        sing-box DNS server used for everything, asked from the exit. HTTPS
        because the house's network refuses port 853 (DNS over TLS).
      '';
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
          nft -f ${guard}
        '';
        postStop = ''
          if [ "$SERVICE_RESULT" = success ]; then
            nft delete table inet mesh_egress 2>/dev/null || true
          fi
        '';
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
