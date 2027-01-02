{ self, nixpkgs, system, vars, flakeHosts, lb, mkHost, mkActiveHost, mkLoadBalancer }:

{
  storage-bootstrap-config =
    let
      cfg = self.nixosConfigurations.k8s-storage-1.config;
      control = self.nixosConfigurations.k8s-control-1.config;
      lib = nixpkgs.lib;
      rule = source: "iptables -A nixos-fw -i ens3 -s ${source} -p tcp --dport 22 -j nixos-fw-accept";
    in
    assert cfg.networking.hostName == "k8s-storage-1";
    assert !cfg.networking.enableIPv6;
    assert cfg.fileSystems."/srv/k8s-shared".device == "/dev/disk/by-uuid/ec7a36e8-8399-4b33-8366-d24a7da2b41f";
    assert cfg.fileSystems."/srv/k8s-shared".fsType == "ext4";
    assert cfg.fileSystems."/srv/k8s-shared".device != cfg.fileSystems."/".device;
    assert lib.elem "nofail" cfg.fileSystems."/srv/k8s-shared".options;
    assert cfg.networking.firewall.enable;
    assert cfg.networking.firewall.backend == "iptables";
    assert !(lib.elem 22 cfg.networking.firewall.allowedTCPPorts);
    assert lib.hasInfix (rule vars.hosts.k8s-control-1.ip4) cfg.networking.firewall.extraCommands;
    assert lib.hasInfix (rule vars.apiLoadBalancer.ip4) cfg.networking.firewall.extraCommands;
    assert cfg.services.openssh.enable && !cfg.services.openssh.openFirewall;
    assert !cfg.services.openssh.settings.PasswordAuthentication;
    assert cfg.services.openssh.settings.PermitRootLogin == "no";
    assert lib.all (key: lib.elem key cfg.users.users.tom.openssh.authorizedKeys.keys)
      control.users.users.tom.openssh.authorizedKeys.keys;
    assert lib.elem (import ../../modules/storage/control1-ssh-key.nix)
      cfg.users.users.tom.openssh.authorizedKeys.keys;
    nixpkgs.legacyPackages.${system}.runCommand "storage-bootstrap-config" { } "touch $out";
  storage-nfs-stage-config =
    let
      cfg = self.nixosConfigurations.k8s-storage-1.config;
      lib = nixpkgs.lib;
      workers = [ vars.hosts.k8s-worker-1.ip4 vars.hosts.k8s-worker-2.ip4 ];
      exportOptions = "rw,sync,root_squash,no_subtree_check,fsid=0,mountpoint";
      rule = source: "iptables -A nixos-fw -i ens3 -s ${source} -p tcp --dport 2049 -j nixos-fw-accept";
    in
    assert cfg.services.nfs.server.enable;
    assert cfg.services.nfs.server.hostName == "10.1.1.123";
    assert cfg.services.nfs.settings.nfsd.vers3 == "n";
    assert cfg.services.nfs.settings.nfsd.vers4 == "y";
    assert lib.all (source: lib.hasInfix "${source}(${exportOptions})" cfg.services.nfs.server.exports) workers;
    assert lib.elem "srv-k8s\\x2dshared.mount" cfg.systemd.services.nfs-server.bindsTo;
    assert lib.elem "srv-k8s\\x2dshared.mount" cfg.systemd.services.nfs-server.after;
    assert cfg.systemd.services.nfs-server.unitConfig.RequiresMountsFor == "/srv/k8s-shared";
    assert lib.elem "nfs-server.service" cfg.systemd.services.nfsdcld.partOf;
    assert !(lib.elem 2049 cfg.networking.firewall.allowedTCPPorts);
    assert lib.all (source: lib.hasInfix (rule source) cfg.networking.firewall.extraCommands) workers;
    nixpkgs.legacyPackages.${system}.runCommand "storage-nfs-stage-config" { } "touch $out";
  storage-nfs-mount-runtime =
    nixpkgs.legacyPackages.${system}.testers.runNixOSTest {
      name = "storage-nfs-mount-runtime";
      nodes.machine = { pkgs, ... }: {
        imports = [ ../../modules/storage/nfs-stage.nix ];
        _module.args.vars = vars;
        virtualisation.fileSystems."/srv/k8s-shared" = {
          device = "/var/lib/nfs-test.img";
          fsType = "ext4";
          options = [ "loop" "nofail" "noauto" ];
        };
        networking.firewall.backend = "iptables";
        environment.systemPackages = [ pkgs.e2fsprogs pkgs.nfs-utils pkgs.iproute2 ];
        virtualisation.memorySize = 768;
      };
      testScript = ''
        machine.start()
        machine.wait_for_unit("multi-user.target")
        machine.succeed("ip netns add worker; ip link add ens3 type veth peer name test-client; ip link set test-client netns worker; ip addr add 10.1.1.123/24 dev ens3; ip link set ens3 up; ip -n worker link set lo up; ip -n worker addr add 10.1.1.71/24 dev test-client; ip -n worker link set test-client up")
        machine.fail("mountpoint -q /srv/k8s-shared")
        machine.fail("systemctl start nfs-server.service")
        machine.fail("systemctl is-active --quiet nfs-server.service")
        machine.succeed("truncate -s 64M /var/lib/nfs-test.img; mkfs.ext4 -F /var/lib/nfs-test.img")
        machine.succeed("systemctl reset-failed; systemctl start nfs-server.service")
        machine.wait_for_unit("nfs-server.service")
        machine.succeed("mountpoint -q /srv/k8s-shared; exportfs -v | grep -F /srv/k8s-shared")
        machine.succeed("mkdir -p /srv/k8s-shared/client-test /mnt/nfs-test; chmod 777 /srv/k8s-shared/client-test")
        machine.succeed("ip netns exec worker sh -c 'mount -t nfs -o vers=4.1,proto=tcp 10.1.1.123:/ /mnt/nfs-test && echo worker1 > /mnt/nfs-test/client-test/worker1 && umount /mnt/nfs-test'")
        machine.succeed("test \"$(stat -c %u:%g /srv/k8s-shared/client-test/worker1)\" = 65534:65534")
        machine.succeed("ip -n worker addr del 10.1.1.71/24 dev test-client; ip -n worker addr add 10.1.1.154/24 dev test-client")
        machine.succeed("ip netns exec worker sh -c 'mount -t nfs -o vers=4.1,proto=tcp 10.1.1.123:/ /mnt/nfs-test && echo worker2 > /mnt/nfs-test/client-test/worker2 && umount /mnt/nfs-test'")
        machine.succeed("grep -Fx worker1 /srv/k8s-shared/client-test/worker1; grep -Fx worker2 /srv/k8s-shared/client-test/worker2")
        machine.succeed("ip -n worker addr del 10.1.1.154/24 dev test-client; ip -n worker addr add 10.1.1.199/24 dev test-client")
        machine.fail("ip netns exec worker timeout 5 bash -c 'echo > /dev/tcp/10.1.1.123/2049'")
        machine.succeed("iptables -I nixos-fw 1 -i ens3 -s 10.1.1.199 -p tcp --dport 2049 -j nixos-fw-accept")
        machine.succeed("ip netns exec worker timeout 5 bash -c 'echo > /dev/tcp/10.1.1.123/2049'")
        machine.fail("ip netns exec worker timeout 20 mount -t nfs -o vers=4.1,proto=tcp 10.1.1.123:/ /mnt/nfs-test")
        machine.succeed(r"systemctl stop 'srv-k8s\x2dshared.mount'")
        machine.wait_until_succeeds("! systemctl is-active --quiet nfs-server.service")
        machine.wait_until_succeeds("! systemctl is-active --quiet nfsdcld.service")
        machine.fail("mountpoint -q /srv/k8s-shared")
        machine.succeed("systemctl start nfs-server.service")
        machine.wait_for_unit("nfs-server.service")
        machine.wait_for_unit("nfsdcld.service")
        machine.succeed("mountpoint -q /srv/k8s-shared")
        machine.wait_until_succeeds("test \"$(journalctl -k -o cat | grep -c 'Using nfsdcld client tracking operations')\" -ge 2")
      '';
    };
  load-balancer-config =
    let
      cfg = (mkLoadBalancer {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      }).config;
      pkgs = nixpkgs.legacyPackages.${system};
    in
    pkgs.runCommand "load-balancer-config" { nativeBuildInputs = [ pkgs.haproxy ]; }
      "haproxy -c -f ${cfg.system.build.toplevel}/etc/haproxy.cfg && touch $out";
  api-ha-stage-config =
    let
      lib = nixpkgs.lib;
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = [
          ../../modules/router/bgp-router-stage.nix
          { k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes; }
        ];
      }).config;
      router = ((mkLoadBalancer hardware).extendModules {
        modules = [ ../../modules/router/bgp-router-stage.nix ];
      }).config;
      serverLine = name: host:
        "server ${name} ${host.ip4}:${toString vars.apiEndpoint.port} check";
      expected = lib.filterAttrs (_: host: host.role == "control-plane") vars.hosts
        // vars.plannedControlPlanes;
    in
    assert lib.all (name: lib.hasInfix (serverLine name expected.${name}) staged.services.haproxy.config)
      (builtins.attrNames expected);
    assert lib.all (name: !(lib.hasInfix (serverLine name vars.plannedControlPlanes.${name})
      router.services.haproxy.config)) (builtins.attrNames vars.plannedControlPlanes);
    assert staged.services.frr.config == router.services.frr.config;
    assert staged.services.frr.bgpd.extraOptions == router.services.frr.bgpd.extraOptions;
    assert staged.networking.firewall.extraCommands == router.networking.firewall.extraCommands;
    assert lib.elem staged.environment.etc."haproxy.cfg".source staged.systemd.services.haproxy.reloadTriggers;
    assert staged.environment.etc."haproxy.cfg".source != router.environment.etc."haproxy.cfg".source;
    nixpkgs.legacyPackages.${system}.runCommand "api-ha-stage-config" {
      nativeBuildInputs = [ nixpkgs.legacyPackages.${system}.haproxy ];
    } "haproxy -c -f ${staged.system.build.toplevel}/etc/haproxy.cfg && touch $out";
  gateway-http-stage-config =
    let
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      apiStage = ((mkLoadBalancer hardware).extendModules {
        modules = [
          ../../modules/router/bgp-router-stage.nix
          { k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes; }
        ];
      }).config;
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = [
          ../../modules/router/bgp-router-stage.nix
          {
            k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
            k8scontrole.gatewayHttpProxy = true;
          }
        ];
      }).config;
      nodes = vars.hosts // vars.plannedControlPlanes;
      expectedServer = name:
        "server ${name} ${nodes.${name}.ip4}:32284 check";
      configFile = pkgs.writeText "gateway-http-stage-haproxy.cfg" staged.services.haproxy.config;
    in
    assert !apiStage.k8scontrole.gatewayHttpProxy;
    assert staged.k8scontrole.gatewayHttpProxy;
    assert lib.hasPrefix apiStage.services.haproxy.config staged.services.haproxy.config;
    assert lib.hasInfix "bind [${lb.ip6}]:80 v6only" staged.services.haproxy.config;
    assert lib.all (name: lib.hasInfix (expectedServer name) staged.services.haproxy.config)
      (builtins.attrNames nodes);
    assert staged.services.frr.config == apiStage.services.frr.config;
    assert staged.services.frr.bgpd.extraOptions == apiStage.services.frr.bgpd.extraOptions;
    assert staged.networking.firewall.extraCommands == apiStage.networking.firewall.extraCommands;
    assert staged.networking.firewall.allowedTCPPorts == apiStage.networking.firewall.allowedTCPPorts;
    pkgs.runCommand "gateway-http-stage-config" { nativeBuildInputs = [ pkgs.haproxy ]; }
      "haproxy -c -f ${configFile} && touch $out";
  bgp-router-stage-config =
    let
      lib = nixpkgs.lib;
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      base = (mkLoadBalancer hardware).config;
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = [ ../../modules/router/bgp-router-stage.nix ];
      }).config;
      validPeer = peer:
        lib.all (ip: lib.all (direction:
          lib.hasInfix "neighbor ${ip} route-map STAGE-DENY ${direction}" staged.services.frr.config
        ) [ "in" "out" ]) [ peer.ip4 peer.ip6 ]
        && lib.hasInfix "iptables -A nixos-fw -i ${vars.iface} -s ${peer.ip4} -d ${lb.ip4} -p tcp --dport 179 -j nixos-fw-accept" staged.networking.firewall.extraCommands
        && lib.hasInfix "ip6tables -A nixos-fw -i ${vars.iface} -s ${peer.ip6} -d ${lb.ip6} -p tcp --dport 179 -j nixos-fw-accept" staged.networking.firewall.extraCommands;
    in
    assert !base.services.frr.bgpd.enable;
    assert staged.services.frr.bgpd.enable;
    assert lib.elem "-n" staged.services.frr.bgpd.extraOptions;
    assert lib.hasInfix "route-map STAGE-DENY deny 10" staged.services.frr.config;
    assert lib.all validPeer (builtins.attrValues (vars.hosts // vars.plannedControlPlanes));
    assert staged.services.haproxy.config == base.services.haproxy.config;
    nixpkgs.legacyPackages.${system}.runCommand "bgp-router-stage-config" { } "touch $out";
  bgp-gateway-routing-config =
    let
      lib = nixpkgs.lib;
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      baseline = ((mkLoadBalancer hardware).extendModules {
        modules = [
          ../../modules/router/bgp-router-stage.nix
          { k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes; }
        ];
      }).config;
      routing = ((mkLoadBalancer hardware).extendModules {
        modules = [
          ../../modules/router/bgp-router-stage.nix
          {
            k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
            k8scontrole.bgpGatewayRouting = true;
          }
        ];
      }).config;
      validPeer = peer:
        lib.hasInfix "neighbor ${peer.ip4} route-map GATEWAY-VIP-IN in" routing.services.frr.config
        && lib.hasInfix "neighbor ${peer.ip4} route-map STAGE-DENY out" routing.services.frr.config
        && lib.hasInfix "neighbor ${peer.ip6} route-map STAGE-DENY in" routing.services.frr.config
        && lib.hasInfix "neighbor ${peer.ip6} route-map STAGE-DENY out" routing.services.frr.config;
    in
    assert !baseline.k8scontrole.bgpGatewayRouting;
    assert routing.k8scontrole.bgpGatewayRouting;
    assert lib.elem "-n" baseline.services.frr.bgpd.extraOptions;
    assert !(lib.elem "-n" routing.services.frr.bgpd.extraOptions);
    assert lib.hasInfix "ip prefix-list GATEWAY-VIP seq 10 permit 198.18.0.1/32" routing.services.frr.config;
    assert lib.hasInfix "match ip address prefix-list GATEWAY-VIP" routing.services.frr.config;
    assert lib.hasInfix "maximum-paths 5" routing.services.frr.config;
    assert lib.all validPeer (builtins.attrValues (vars.hosts // vars.plannedControlPlanes));
    assert routing.services.haproxy.config == baseline.services.haproxy.config;
    assert routing.networking.firewall.extraCommands == baseline.networking.firewall.extraCommands;
    nixpkgs.legacyPackages.${system}.runCommand "bgp-gateway-routing-config" { } "touch $out";
  bgp-gateway-http-config =
    let
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      routing = ((mkLoadBalancer hardware).extendModules {
        modules = [
          ../../modules/router/bgp-router-stage.nix
          {
            k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
            k8scontrole.bgpGatewayRouting = true;
          }
        ];
      }).config;
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = [
          ../../modules/router/bgp-router-stage.nix
          {
            k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
            k8scontrole.bgpGatewayRouting = true;
            k8scontrole.gatewayVipHttpProxy = true;
          }
        ];
      }).config;
      configFile = pkgs.writeText "bgp-gateway-http-haproxy.cfg" staged.services.haproxy.config;
    in
    assert !routing.k8scontrole.gatewayVipHttpProxy;
    assert staged.k8scontrole.gatewayVipHttpProxy;
    assert lib.hasPrefix routing.services.haproxy.config staged.services.haproxy.config;
    assert lib.hasInfix "bind ${lb.ip4}:18080" staged.services.haproxy.config;
    assert lib.hasInfix "server shared_gateway 198.18.0.1:80 check" staged.services.haproxy.config;
    assert staged.services.frr.config == routing.services.frr.config;
    assert staged.services.frr.bgpd.extraOptions == routing.services.frr.bgpd.extraOptions;
    assert staged.networking.firewall.extraCommands == routing.networking.firewall.extraCommands;
    assert lib.sort builtins.lessThan staged.networking.firewall.allowedTCPPorts
      == lib.sort builtins.lessThan (routing.networking.firewall.allowedTCPPorts ++ [ 18080 ]);
    pkgs.runCommand "bgp-gateway-http-config" { nativeBuildInputs = [ pkgs.haproxy ]; }
      "haproxy -c -f ${configFile} && touch $out";
  bgp-gateway-protocol-test-config =
    let
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      baseModules = [
        ../../modules/router/bgp-router-stage.nix
        {
          k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
          k8scontrole.bgpGatewayRouting = true;
          k8scontrole.gatewayVipHttpProxy = true;
        }
      ];
      baseline = ((mkLoadBalancer hardware).extendModules {
        modules = baseModules;
      }).config;
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = baseModules ++ [ { k8scontrole.gatewayVipProtocolTest = true; } ];
      }).config;
      configFile = pkgs.writeText "gateway-protocol-test-haproxy.cfg" staged.services.haproxy.config;
      udp = staged.systemd.services.gateway-vip-udp-test;
    in
    assert !baseline.k8scontrole.gatewayVipProtocolTest;
    assert lib.hasPrefix baseline.services.haproxy.config staged.services.haproxy.config;
    assert lib.hasInfix "bind ${lb.ip4}:8080" staged.services.haproxy.config;
    assert lib.hasInfix "server shared_gateway_tcp 198.18.0.1:8080 check" staged.services.haproxy.config;
    assert staged.services.frr.config == baseline.services.frr.config;
    assert staged.networking.firewall.allowedTCPPorts == baseline.networking.firewall.allowedTCPPorts;
    assert staged.networking.firewall.allowedUDPPorts == baseline.networking.firewall.allowedUDPPorts;
    assert lib.hasInfix "-i ${vars.iface} -d ${lb.ip4} -p tcp --dport 8080" staged.networking.firewall.extraCommands;
    assert lib.hasInfix "-i ${vars.iface} -d ${lb.ip4} -p udp --dport 15353" staged.networking.firewall.extraCommands;
    assert udp.serviceConfig.DynamicUser;
    assert lib.hasInfix "UDP4-RECVFROM:15353,bind=${lb.ip4},reuseaddr,fork UDP4:198.18.0.1:5353"
      udp.serviceConfig.ExecStart;
    pkgs.runCommand "bgp-gateway-protocol-test-config" { nativeBuildInputs = [ pkgs.haproxy ]; }
      "haproxy -c -f ${configFile} && touch $out";
  bgp-gateway-ipv6-http-test-config =
    let
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      baseModules = [
        ../../modules/router/bgp-router-stage.nix
        {
          k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
          k8scontrole.bgpGatewayRouting = true;
          k8scontrole.gatewayVipHttpProxy = true;
        }
      ];
      baseline = ((mkLoadBalancer hardware).extendModules {
        modules = baseModules;
      }).config;
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = baseModules ++ [ { k8scontrole.gatewayVipIpv6HttpTest = true; } ];
      }).config;
      configFile = pkgs.writeText "gateway-ipv6-http-test-haproxy.cfg" staged.services.haproxy.config;
    in
    assert !baseline.k8scontrole.gatewayVipIpv6HttpTest;
    assert lib.hasPrefix baseline.services.haproxy.config staged.services.haproxy.config;
    assert lib.hasInfix "bind [${lb.ip6}]:80 v6only" staged.services.haproxy.config;
    assert lib.hasInfix "default_backend gateway_vip" staged.services.haproxy.config;
    assert staged.services.frr.config == baseline.services.frr.config;
    assert staged.services.frr.bgpd.extraOptions == baseline.services.frr.bgpd.extraOptions;
    assert staged.networking.firewall.allowedTCPPorts == baseline.networking.firewall.allowedTCPPorts;
    assert lib.hasInfix "ip6tables -A nixos-fw -i ${vars.iface} -d ${lb.ip6} -p tcp --dport 80 -j nixos-fw-accept"
      staged.networking.firewall.extraCommands;
    pkgs.runCommand "bgp-gateway-ipv6-http-test-config" { nativeBuildInputs = [ pkgs.haproxy ]; }
      "haproxy -c -f ${configFile} && touch $out";
  bgp-gateway-ipv6-https-test-config =
    let
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      baseModules = [
        ../../modules/router/bgp-router-stage.nix
        {
          k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
          k8scontrole.bgpGatewayRouting = true;
          k8scontrole.gatewayVipHttpProxy = true;
          k8scontrole.gatewayVipIpv6HttpTest = true;
        }
      ];
      baseline = ((mkLoadBalancer hardware).extendModules {
        modules = baseModules;
      }).config;
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = baseModules ++ [ { k8scontrole.gatewayVipIpv6HttpsTest = true; } ];
      }).config;
      configFile = pkgs.writeText "gateway-ipv6-https-test-haproxy.cfg" staged.services.haproxy.config;
    in
    assert !baseline.k8scontrole.gatewayVipIpv6HttpsTest;
    assert lib.hasPrefix baseline.services.haproxy.config staged.services.haproxy.config;
    assert lib.hasInfix "bind [${lb.ip6}]:443 v6only" staged.services.haproxy.config;
    assert lib.hasInfix "default_backend gateway_vip_https" staged.services.haproxy.config;
    assert lib.hasInfix "server shared_gateway_https 198.18.0.1:443 check" staged.services.haproxy.config;
    assert staged.services.frr.config == baseline.services.frr.config;
    assert staged.services.frr.bgpd.extraOptions == baseline.services.frr.bgpd.extraOptions;
    assert staged.networking.firewall.allowedTCPPorts == baseline.networking.firewall.allowedTCPPorts;
    assert staged.networking.firewall.allowedUDPPorts == baseline.networking.firewall.allowedUDPPorts;
    assert lib.hasInfix "ip6tables -A nixos-fw -i ${vars.iface} -d ${lb.ip6} -p tcp --dport 80 -j nixos-fw-accept"
      staged.networking.firewall.extraCommands;
    assert lib.hasInfix "ip6tables -A nixos-fw -i ${vars.iface} -d ${lb.ip6} -p tcp --dport 443 -j nixos-fw-accept"
      staged.networking.firewall.extraCommands;
    pkgs.runCommand "bgp-gateway-ipv6-https-test-config" { nativeBuildInputs = [ pkgs.haproxy ]; }
      "haproxy -c -f ${configFile} && touch $out";
  api-ipv6-stage-config =
    let
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      baseModules = [
        ../../modules/router/bgp-router-stage.nix
        {
          k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
          k8scontrole.bgpGatewayRouting = true;
          k8scontrole.gatewayVipHttpProxy = true;
          k8scontrole.gatewayVipIpv6HttpTest = true;
          k8scontrole.gatewayVipIpv6HttpsTest = true;
        }
      ];
      baseline = ((mkLoadBalancer hardware).extendModules { modules = baseModules; }).config;
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = baseModules ++ [ { k8scontrole.apiIpv6Proxy = true; } ];
      }).config;
      active = self.nixosConfigurations.${lb.name}.config;
      baselineFirewallLines = lib.filter
        (line: builtins.match "[[:space:]]*" line == null)
        (lib.splitString "\n" baseline.networking.firewall.extraCommands);
      configFile = pkgs.writeText "api-ipv6-stage-haproxy.cfg" staged.services.haproxy.config;
    in
    assert vars.apiEndpoint.port == 6443;
    assert !baseline.k8scontrole.apiIpv6Proxy;
    assert staged.k8scontrole.apiIpv6Proxy;
    assert active.services.haproxy.config == staged.services.haproxy.config;
    assert active.services.frr.config == staged.services.frr.config;
    assert active.networking.firewall.extraCommands == staged.networking.firewall.extraCommands;
    assert lib.hasPrefix baseline.services.haproxy.config staged.services.haproxy.config;
    assert lib.hasInfix "bind ${lb.ip4}:6443" baseline.services.haproxy.config;
    assert lib.hasInfix "bind [${lb.ip6}]:${toString vars.apiEndpoint.port} v6only\n  default_backend control_planes"
      staged.services.haproxy.config;
    assert staged.services.frr.config == baseline.services.frr.config;
    assert staged.services.frr.bgpd.extraOptions == baseline.services.frr.bgpd.extraOptions;
    assert staged.networking.firewall.allowedTCPPorts == baseline.networking.firewall.allowedTCPPorts;
    assert staged.networking.firewall.allowedUDPPorts == baseline.networking.firewall.allowedUDPPorts;
    assert lib.all (line: lib.hasInfix line staged.networking.firewall.extraCommands) baselineFirewallLines;
    assert lib.hasInfix "/var/lib/k8scontrole/api-ipv6-source" staged.networking.firewall.extraCommands;
    pkgs.runCommand "api-ipv6-stage-config" { nativeBuildInputs = [ pkgs.haproxy ]; }
      ''
        haproxy -c -f ${configFile}
        mkdir "$TMPDIR/bin"
        cat > "$TMPDIR/bin/ip6tables" <<'EOF'
        #!${pkgs.bash}/bin/bash
        if [ "''${API_TEST_FAIL:-0}" = 1 ]; then exit 1; fi
        printf '%s\n' "$@" > "$API_TEST_CAPTURE"
        EOF
        chmod +x "$TMPDIR/bin/ip6tables"
        export PATH="$TMPDIR/bin:$PATH"
        export API_TEST_CAPTURE="$TMPDIR/captured"
        sourceFile="$TMPDIR/source"
        script=${../../modules/router/api-ipv6-firewall.sh}
        if bash "$script" ens3 2001:db8::2 ${toString vars.apiEndpoint.port} "$sourceFile"; then exit 1; fi
        test ! -e "$API_TEST_CAPTURE"
        printf '%s\n' '::/0' > "$sourceFile"
        if bash "$script" ens3 2001:db8::2 ${toString vars.apiEndpoint.port} "$sourceFile"; then exit 1; fi
        test ! -e "$API_TEST_CAPTURE"
        printf '%s\n' '2001:db8::1' > "$sourceFile"
        bash "$script" ens3 2001:db8::2 ${toString vars.apiEndpoint.port} "$sourceFile"
        printf '%s\n' -A nixos-fw -i ens3 -s 2001:db8::1/128 \
          -d 2001:db8::2 -p tcp --dport ${toString vars.apiEndpoint.port} -j nixos-fw-accept > "$TMPDIR/expected"
        cmp "$TMPDIR/expected" "$API_TEST_CAPTURE"
        export API_TEST_FAIL=1
        if bash "$script" ens3 2001:db8::2 ${toString vars.apiEndpoint.port} "$sourceFile"; then exit 1; fi
        touch "$out"
      '';
  ingress-gateway-migration-config =
    let
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      baseModules = [
        ../../modules/router/bgp-router-stage.nix
        {
          k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes;
          k8scontrole.bgpGatewayRouting = true;
          k8scontrole.gatewayVipHttpProxy = true;
          k8scontrole.gatewayVipIpv6HttpTest = true;
          k8scontrole.gatewayVipIpv6HttpsTest = true;
        }
      ];
      mkStage = enabled: ((mkLoadBalancer hardware).extendModules {
        modules = baseModules ++ [ { k8scontrole.ingressGatewayMigrationDemo = enabled; } ];
      }).config;
      baseline = mkStage false;
      staged = mkStage true;
      configFile = pkgs.writeText "migration-proxy-haproxy.cfg" staged.services.haproxy.config;
      nodes = vars.hosts // vars.plannedControlPlanes;
    in
    assert !baseline.k8scontrole.ingressGatewayMigrationDemo;
    assert staged.k8scontrole.ingressGatewayMigrationDemo;
    assert lib.hasPrefix baseline.services.haproxy.config staged.services.haproxy.config;
    assert lib.hasInfix "bind [${lb.ip6}]:18081 v6only" staged.services.haproxy.config;
    assert lib.hasInfix "default_backend ingress_gateway_migration_proxy" staged.services.haproxy.config;
    assert lib.all (name: lib.hasInfix "server ${name} ${nodes.${name}.ip4}:31881 check"
      staged.services.haproxy.config) (builtins.attrNames nodes);
    assert staged.services.frr.config == baseline.services.frr.config;
    assert staged.services.frr.bgpd.extraOptions == baseline.services.frr.bgpd.extraOptions;
    assert staged.networking.firewall.allowedTCPPorts == baseline.networking.firewall.allowedTCPPorts;
    assert staged.networking.firewall.allowedUDPPorts == baseline.networking.firewall.allowedUDPPorts;
    assert lib.hasInfix "ip6tables -A nixos-fw -i ${vars.iface} -d ${lb.ip6} -p tcp --dport 18081 -j nixos-fw-accept"
      staged.networking.firewall.extraCommands;
    assert lib.replaceStrings
      [ "ip6tables -A nixos-fw -i ${vars.iface} -d ${lb.ip6} -p tcp --dport 18081 -j nixos-fw-accept\n" ]
      [ "" ] staged.networking.firewall.extraCommands == baseline.networking.firewall.extraCommands;
    pkgs.runCommand "ingress-gateway-migration-config" { nativeBuildInputs = [ pkgs.haproxy ]; } ''
      haproxy -c -f ${configFile}
      touch $out
    '';
  bgp-gateway-selection =
    let
      pkgs = nixpkgs.legacyPackages.${system};
      python = pkgs.python3.withPackages (packages: [ packages.pyyaml ]);
    in
    pkgs.runCommand "bgp-gateway-selection" { nativeBuildInputs = [ pkgs.kubectl python ]; } ''
      python - <<'PY'
      import subprocess
      import yaml

      def render(path):
          return list(yaml.safe_load_all(subprocess.check_output(
              ["kubectl", "kustomize", path], text=True
          )))

      cilium = render("${../../platform/cilium}")
      lab = render("${../bgp-route-test}")
      peers = {
          obj["metadata"]["name"]: obj
          for obj in cilium if obj["kind"] == "CiliumBGPPeerConfig"
      }
      resources = {obj["kind"]: obj for obj in lab}
      selector = {"bgp-test": "isolated"}
      gateway_selector = {
          "io.kubernetes.service.namespace": "platform-gateway",
          "io.kubernetes.service.name": "cilium-gateway-shared",
      }
      assert peers["frr-ipv4"]["spec"]["families"] == [{
          "afi": "ipv4", "safi": "unicast",
          "advertisements": {
              "matchLabels": {"platform.example.org/bgp-advertisement": "gateway"},
          },
      }]
      assert peers["frr-ipv6"]["spec"]["families"] == [{
          "afi": "ipv6", "safi": "unicast",
      }]
      pools = [obj for obj in cilium if obj["kind"] == "CiliumLoadBalancerIPPool"]
      adverts = [obj for obj in cilium if obj["kind"] == "CiliumBGPAdvertisement"]
      assert len(pools) == 1 and len(adverts) == 1
      assert pools[0]["spec"]["blocks"] == [{"cidr": "198.18.0.1/32"}]
      assert pools[0]["spec"]["serviceSelector"]["matchLabels"] == gateway_selector
      assert adverts[0]["metadata"]["labels"] == {
          "platform.example.org/bgp-advertisement": "gateway",
      }
      assert adverts[0]["spec"]["advertisements"] == [{
          "advertisementType": "Service",
          "service": {"addresses": ["LoadBalancerIP"]},
          "selector": {"matchLabels": gateway_selector},
      }]
      service = resources["Service"]
      pool = resources["CiliumLoadBalancerIPPool"]
      advert = resources["CiliumBGPAdvertisement"]
      assert service["metadata"]["namespace"] == "gateway-demo-backend"
      assert service["metadata"]["labels"] == selector
      assert service["spec"]["allocateLoadBalancerNodePorts"] is False
      assert service["spec"]["externalTrafficPolicy"] == "Cluster"
      assert pool["spec"]["blocks"] == [{"cidr": "198.18.0.1/32"}]
      assert pool["spec"]["serviceSelector"]["matchLabels"] == selector
      assert advert["metadata"]["labels"] == selector
      assert advert["spec"]["advertisements"] == [{
          "advertisementType": "Service",
          "service": {"addresses": ["LoadBalancerIP"]},
          "selector": {"matchLabels": selector},
      }]
      PY
      touch "$out"
    '';
  bgp-router-stage-runtime =
    nixpkgs.legacyPackages.${system}.testers.runNixOSTest {
      name = "bgp-router-stage-runtime";
      nodes.router = { lib, ... }: {
        imports = [
          ({ config, lib, ... }: import ../../modules/router/bgp-router-stage.nix {
            inherit config lib vars;
            host = lb;
            name = lb.name;
          })
        ];
        networking.firewall.backend = "iptables";
        virtualisation.memorySize = 768;
        virtualisation.vlans = lib.mkForce [ ];
        virtualisation.qemu.networkingOptions = lib.mkForce [ "-nic none" ];
      };
      testScript = ''
        start_all()
        router.wait_for_unit("frr.service")
        router.wait_until_succeeds("vtysh -c 'show bgp summary'")
        assert router.succeed("ls /sys/class/net").split() == ["lo"]
        running = router.succeed("vtysh -c 'show running-config'")
        assert "router bgp ${toString vars.bgp.routerAsn}" in running
        assert "route-map STAGE-DENY deny 10" in running
        for peer in ${builtins.toJSON (builtins.attrValues (vars.hosts // vars.plannedControlPlanes))}:
            for address in (peer["ip4"], peer["ip6"]):
                assert f"neighbor {address} remote-as ${toString vars.bgp.nodeAsn}" in running
                for direction in ("in", "out"):
                    assert f"neighbor {address} route-map STAGE-DENY {direction}" in running
        router.succeed("ps -C bgpd -o args= | grep -E -- '(^| )-n( |$)'")
        assert not router.succeed("ip -4 route show proto bgp; ip -6 route show proto bgp").strip()
      '';
    };
  planned-control-plane-network =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          host = flakeHosts.${name};
          cfg = self.nixosConfigurations.${name}.config;
          iface = host.iface or vars.iface;
          hasRule = rule: lib.hasInfix rule cfg.networking.firewall.extraCommands;
          proxyRules = lib.filter (lib.hasInfix " -t mangle -I nixos-fw-rpfilter 1 ")
            (lib.splitString "\n" cfg.networking.firewall.extraCommands);
          validPeer = peer:
            lib.all hasRule [
              "iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 10250 -j nixos-fw-accept"
              "ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p tcp --dport 10250 -j nixos-fw-accept"
              "iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p udp --dport 8473 -j nixos-fw-accept"
              "iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 4240 -j nixos-fw-accept"
              "ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p udp --dport 8473 -j nixos-fw-accept"
              "ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p tcp --dport 4240 -j nixos-fw-accept"
            ]
            && (host.role != "control-plane" || hasRule
              "iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 6443 -j nixos-fw-accept");
        in
        lib.all validPeer (builtins.attrValues vars.plannedControlPlanes)
        && cfg.networking.firewall.checkReversePath == "loose"
        && lib.all hasRule [
          "iptables -t mangle -I nixos-fw-rpfilter 1 -m mark --mark 0x200/0xf00 -m rpfilter --loose -j RETURN"
          "ip6tables -t mangle -I nixos-fw-rpfilter 1 -m mark --mark 0x200/0xf00 -m rpfilter --loose -j RETURN"
        ]
        && builtins.length proxyRules == 2
        && lib.all (peerName:
          lib.hasInfix "${vars.plannedControlPlanes.${peerName}.ip4} ${peerName}"
            cfg.networking.extraHosts) (builtins.attrNames vars.plannedControlPlanes)
        && (host.role != "control-plane" || cfg.networking.hosts."127.0.0.2" == [ ]);
    in
    assert lib.all validNode (builtins.attrNames flakeHosts);
    nixpkgs.legacyPackages.${system}.runCommand "planned-control-plane-network" { } "touch $out";
}
