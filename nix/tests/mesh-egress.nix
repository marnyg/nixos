# mesh-egress as the untrusted router sees it. The mesh is a stand-in:
# talosmesh0 is a veth into a namespace that answers for the exit's name
# and port, and a process of the mesh user carries the bytes to the exit
# in the open network, which is the shape irohup has.
#
#   client ── cafe (router, its DNS) ── internet: home (the exit), web
{ pkgs, module }:
let
  py = pkgs.writers.writePython3 "udp-echo" { } ''
    import socket
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("0.0.0.0", 7777))
    while True:
        _, a = s.recvfrom(100)
        s.sendto(a[0].encode(), a)
  '';
  udpAsk = pkgs.writers.writePython3Bin "udp-ask" { } ''
    import socket
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(5)
    s.sendto(b"x", ("203.0.113.5", 7777))
    print(s.recv(100).decode())
  '';
  # talos-mesh's options as mesh-egress reads them.
  fakeMesh = { lib, ... }: {
    options.modules.nixos.services.talos-mesh = {
      enable = lib.mkEnableOption "";
      user = lib.mkOption { default = "talosmesh"; };
      hub = lib.mkOption { default = "https://hub.example"; };
      forward = lib.mkOption { default = { }; };
    };
    config.networking.firewall.enable = false;
    config.networking.useDHCP = false;
    config.environment.systemPackages = [ pkgs.nftables ];
  };
  addr = a: l: { ipv4.addresses = [{ address = a; prefixLength = l; }]; };
in
pkgs.testers.runNixOSTest {
  name = "mesh-egress";
  nodes = {
    cafe = { lib, ... }: {
      virtualisation.vlans = [ 1 2 ];
      networking.useDHCP = false;
      networking.firewall.enable = false;
      networking.interfaces.eth1 = lib.mkForce (addr "10.10.20.1" 24 // { ipv6.addresses = [{ address = "2001:db8:1::1"; prefixLength = 64; }]; });
      networking.interfaces.eth2 = lib.mkForce (addr "203.0.113.1" 24 // { ipv6.addresses = [{ address = "2001:db8:2::1"; prefixLength = 64; }]; });
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
      boot.kernel.sysctl."net.ipv6.conf.all.forwarding" = 1;
      services.dnsmasq = {
        enable = true;
        settings = { no-resolv = true; log-queries = true; address = [ "/web.example/203.0.113.5" "/hub.example/203.0.113.9" ]; };
      };
      environment.systemPackages = [ pkgs.tcpdump ];
    };
    web = { lib, ... }: {
      virtualisation.vlans = [ 2 ];
      networking.useDHCP = false;
      networking.firewall.enable = false;
      networking.interfaces.eth1.ipv4 = lib.mkForce (addr "203.0.113.5" 24).ipv4;
      networking.interfaces.eth1.ipv6.addresses = [{ address = "2001:db8:2::5"; prefixLength = 64; }];
      networking.defaultGateway = "203.0.113.1";
      networking.defaultGateway6 = "2001:db8:2::1";
      systemd.services.sink = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = "${pkgs.socat}/bin/socat TCP6-LISTEN:7000,fork,reuseaddr /dev/null"; };
      services.nginx.enable = true;
      services.nginx.virtualHosts.default.locations."/".return = "200 $remote_addr";
      services.dnsmasq = { enable = true; settings = { no-resolv = true; address = "/web.example/203.0.113.5"; }; };
      systemd.services.echo = { wantedBy = [ "multi-user.target" ]; serviceConfig.ExecStart = py; };
    };
    home = { lib, ... }: {
      imports = [ module fakeMesh ];
      virtualisation.vlans = [ 2 ];
      networking.interfaces.eth1 = lib.mkForce (addr "203.0.113.80" 24);
      networking.defaultGateway = "203.0.113.1";
      modules.nixos.services.talos-mesh = { enable = true; forward.tcp = "127.0.0.1:*"; };
      modules.nixos.services.mesh-egress.serve = true;
      # Something on the house LAN the exit must not lead to.
      services.nginx.enable = true;
      systemd.services.mesh-in = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.socat}/bin/socat TCP-LISTEN:9000,fork,reuseaddr TCP:127.0.0.1:18990";
      };
    };
    client = { lib, config, ... }: {
      imports = [ module fakeMesh ];
      virtualisation.vlans = [ 1 ];
      networking.interfaces.eth1 = lib.mkForce (addr "10.10.20.50" 24 // { ipv6.addresses = [{ address = "2001:db8:1::50"; prefixLength = 64; }]; });
      networking.defaultGateway = "10.10.20.1";
      networking.defaultGateway6 = "2001:db8:1::1";
      networking.nameservers = [ "10.10.20.1" ];
      services.resolved.enable = true;
      users.groups.talosmesh = { };
      users.users.talosmesh = { isSystemUser = true; group = "talosmesh"; };
      modules.nixos.services.talos-mesh.enable = true;
      modules.nixos.services.mesh-egress = {
        enable = true;
        dns = { type = "tcp"; server = "203.0.113.5"; };
        bootstrapDns = "10.10.20.1";
      };
      environment.systemPackages = [ udpAsk ];
      # A connection that is open before the tunnel is, and keeps talking.
      systemd.services.chatty = {
        serviceConfig.ExecStart = "${pkgs.writeShellScript "chatty" "while echo x; do sleep 0.2; done | ${pkgs.socat}/bin/socat -u - \"TCP6:[2001:db8:2::5]:7000\""}";
      };
      systemd.services.mesh-if = {
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-resolved.service" ];
        path = [ pkgs.iproute2 config.systemd.package ];
        serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
        script = ''
          ip netns add mesh
          ip link add talosmesh0 type veth peer name m0 netns mesh
          ip addr add 198.18.0.1/32 dev talosmesh0
          ip link set talosmesh0 up
          ip route add 198.18.0.0/15 dev talosmesh0
          ip -n mesh link set lo up
          ip -n mesh addr add 198.18.0.2/15 dev m0
          ip -n mesh addr add 198.18.1.4/15 dev m0
          ip -n mesh link set m0 up
          resolvectl dns talosmesh0 198.18.0.2
          resolvectl domain talosmesh0 '~mesh.internal'
        '';
      };
      systemd.services.mesh-ns = {
        wantedBy = [ "multi-user.target" ];
        requires = [ "mesh-if.service" ];
        after = [ "mesh-if.service" ];
        serviceConfig.NetworkNamespacePath = "/run/netns/mesh";
        script = ''
          ${pkgs.dnsmasq}/bin/dnsmasq -k --conf-file=/dev/null -u root --no-resolv --no-hosts --address=/nixos.mesh.internal/198.18.1.4 &
          exec ${pkgs.socat}/bin/socat TCP-LISTEN:18990,fork,reuseaddr UNIX-CONNECT:/run/mesh/s
        '';
      };
      systemd.services.mesh-out = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          User = "talosmesh";
          RuntimeDirectory = "mesh";
          ExecStart = "${pkgs.socat}/bin/socat UNIX-LISTEN:/run/mesh/s,fork,mode=666 TCP:203.0.113.80:9000";
        };
      };
    };
  };

  testScript = ''
    start_all()
    for m in (cafe, web, home, client):
        m.wait_for_unit("multi-user.target")
    get = "curl -s --max-time 8 http://web.example/"

    with subtest("off: the router is on the path"):
        assert client.wait_until_succeeds(get).strip() == "10.10.20.50"

    client.wait_until_succeeds("curl -s --max-time 4 'http://[2001:db8:2::5]/'")
    client.succeed("systemctl start chatty; sleep 1; systemctl is-active chatty")

    client.succeed("systemctl start mesh-egress")
    client.wait_until_succeeds("ip link show meshegress0")
    assert client.wait_until_succeeds(get).strip() == "203.0.113.80"

    cafe.succeed("tcpdump -i eth1 -n -U -w /tmp/cap 'src host 10.10.20.50 or src host 2001:db8:1::50' >&2 & sleep 1")
    cafe.succeed("journalctl --rotate && journalctl --vacuum-time=1s")

    with subtest("on: TCP, UDP and names leave from home"):
        client.succeed("resolvectl flush-caches")
        assert client.succeed(get).strip() == "203.0.113.80"
        assert client.succeed("udp-ask").strip() == "203.0.113.80"

    with subtest("more flows at once than a mesh connection has streams"):
        out = client.succeed("seq 200 | xargs -P200 -I{} curl -s -o /dev/null --max-time 15 -w '%{http_code}/%{exitcode} ' http://203.0.113.5/ || true")
        assert out.split() == ["200/0"] * 200, sorted(set(out.split()))

    with subtest("the exit leads to the internet, not to the house"):
        client.fail("curl -s --max-time 4 http://10.10.20.1/")
        client.fail("curl -s --max-time 4 http://127.0.0.1:18990/")

    with subtest("a crash does not open the gate"):
        client.succeed("systemctl kill -s KILL mesh-egress; curl -s --max-time 1 http://203.0.113.5/ | grep -v 10.10.20.50 || true")
        client.succeed("nft list table inet mesh_egress")
        client.wait_until_succeeds(get, timeout=60)

    with subtest("IPv6 does not leak"):
        client.fail("systemctl is-active chatty")
        client.fail("curl -s --max-time 4 'http://[2001:db8:2::5]/'")

    with subtest("fails closed"):
        client.succeed("systemctl stop mesh-out")
        client.fail(get)
        client.fail("udp-ask")
        client.succeed("getent hosts hub.example")  # what irohup needs to come back
        client.succeed("systemctl start mesh-out")
        client.wait_until_succeeds(get, timeout=60)

    with subtest("the router saw only the mesh"):
        cafe.succeed("sleep 1; pkill tcpdump; sleep 1")
        seen = cafe.succeed("tcpdump -n -r /tmp/cap 2>/dev/null | grep -v 'ARP\\|ICMP6\\|203.0.113.80.9000' || true")
        print(seen)
        for line in seen.splitlines():
            assert "10.10.20.1.53" in line and "hub.example" in line, line
        q = cafe.succeed("journalctl -u dnsmasq --no-pager | grep 'query\\[' | grep -v hub.example || true")
        assert q.strip() == "", q

    with subtest("off again"):
        client.succeed("systemctl stop mesh-egress")
        assert client.wait_until_succeeds(get).strip() == "10.10.20.50"
  '';
}
