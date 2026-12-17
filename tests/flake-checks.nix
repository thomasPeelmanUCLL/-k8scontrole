{ self, nixpkgs, system, vars, flakeHosts, lb, mkHost, mkActiveHost, mkLoadBalancer }:

nixpkgs.lib.mapAttrs
  (_: c: c.config.system.build.toplevel)
  self.nixosConfigurations
// {
  kube-proxy-free-workers =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          baseline = (mkHost name
            (vars.hosts.${name} // { disableKubeProxy = false; })).config;
          target = self.nixosConfigurations.${name}.config;
        in
        baseline.services.kubernetes.proxy.enable
        && !target.services.kubernetes.proxy.enable
        && target.services.kubernetes.kubelet.enable
        && target.services.kubernetes.kubelet.nodeIp == baseline.services.kubernetes.kubelet.nodeIp
        && target.services.kubernetes.kubelet.kubeconfig.server == baseline.services.kubernetes.kubelet.kubeconfig.server
        && target.services.kubernetes.easyCerts == baseline.services.kubernetes.easyCerts
        && !(builtins.hasAttr "kubeProxyClient" target.services.kubernetes.pki.certs)
        && !(builtins.hasAttr "kubeProxyClient" target.services.certmgr.specs)
        && builtins.toJSON target.services.certmgr.specs.kubelet == builtins.toJSON baseline.services.certmgr.specs.kubelet
        && builtins.toJSON target.services.certmgr.specs.kubeletClient == builtins.toJSON baseline.services.certmgr.specs.kubeletClient;
    in
    assert lib.all validNode [ "k8s-worker-1" "k8s-worker-2" ];
    nixpkgs.legacyPackages.${system}.runCommand "kube-proxy-free-workers" { } "touch $out";
  kube-proxy-free-control-1 =
    let
      lib = nixpkgs.lib;
      baseline = ((mkHost "k8s-control-1"
        (vars.hosts.k8s-control-1 // { disableKubeProxy = false; })).extendModules {
          modules = [ ../modules/etcd-peer-preparation.nix ];
        }).config;
      target = self.nixosConfigurations.k8s-control-1.config;
      services = [ "etcd" "cfssl" "kube-apiserver" "kube-controller-manager" "kube-scheduler" "kubelet" ];
    in
    assert baseline.services.kubernetes.proxy.enable;
    assert !target.services.kubernetes.proxy.enable;
    assert lib.all (service:
      target.systemd.services.${service}.enable
      && target.systemd.services.${service}.enable == baseline.systemd.services.${service}.enable) services;
    assert target.services.etcd.listenPeerUrls == baseline.services.etcd.listenPeerUrls;
    assert target.services.etcd.listenClientUrls == baseline.services.etcd.listenClientUrls;
    assert target.services.etcd.initialCluster == baseline.services.etcd.initialCluster;
    assert !(builtins.hasAttr "kubeProxyClient" target.services.kubernetes.pki.certs);
    assert !(builtins.hasAttr "kubeProxyClient" target.services.certmgr.specs);
    assert builtins.toJSON target.services.certmgr.specs
      == builtins.toJSON (builtins.removeAttrs baseline.services.certmgr.specs [ "kubeProxyClient" ]);
    nixpkgs.legacyPackages.${system}.runCommand "kube-proxy-free-control-1" { } "touch $out";
  kube-proxy-free-secondary-controls =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          baseline = (mkActiveHost name
            (flakeHosts.${name} // { disableKubeProxy = false; })).config;
          target = self.nixosConfigurations.${name}.config;
          services = [ "etcd" "kube-apiserver" "kube-controller-manager" "kube-scheduler" "kubelet" ];
        in
        baseline.services.kubernetes.proxy.enable
        && baseline.systemd.services.kube-proxy.enable
        && !target.services.kubernetes.proxy.enable
        && !target.systemd.services.kube-proxy.enable
        && lib.all (service:
          target.systemd.services.${service}.enable
          && target.systemd.services.${service}.enable == baseline.systemd.services.${service}.enable) services
        && target.services.etcd.initialCluster == baseline.services.etcd.initialCluster
        && target.services.etcd.initialClusterState == baseline.services.etcd.initialClusterState
        && target.services.etcd.listenPeerUrls == baseline.services.etcd.listenPeerUrls
        && target.services.etcd.listenClientUrls == baseline.services.etcd.listenClientUrls
        && target.services.kubernetes.apiserver.extraOpts == baseline.services.kubernetes.apiserver.extraOpts
        && target.services.kubernetes.kubelet.nodeIp == baseline.services.kubernetes.kubelet.nodeIp
        && target.systemd.services.kube-certmgr-bootstrap.script == baseline.systemd.services.kube-certmgr-bootstrap.script
        && !(builtins.hasAttr "kubeProxyClient" target.services.kubernetes.pki.certs)
        && !(builtins.hasAttr "kubeProxyClient" target.services.certmgr.specs)
        && builtins.toJSON target.services.certmgr.specs
          == builtins.toJSON (builtins.removeAttrs baseline.services.certmgr.specs [ "kubeProxyClient" ]);
    in
    assert lib.all validNode (builtins.attrNames vars.plannedControlPlanes);
    nixpkgs.legacyPackages.${system}.runCommand "kube-proxy-free-secondary-controls" { } "touch $out";
  kubernetes-ca-fingerprint =
    let
      pkgs = nixpkgs.legacyPackages.${system};
    in
    pkgs.runCommand "kubernetes-ca-fingerprint" { nativeBuildInputs = [ pkgs.openssl ]; } ''
      set -o pipefail
      fingerprint=$(openssl x509 -in ${../pki/kubernetes-ca.pem} -outform DER | sha256sum | cut -d ' ' -f 1)
      test "$fingerprint" = c61b8419159e265517e5f66732c14999371719beb5a6b8f5caa0c485dc04e295
      touch "$out"
    '';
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
          ../modules/bgp-router-stage.nix
          { k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes; }
        ];
      }).config;
      router = ((mkLoadBalancer hardware).extendModules {
        modules = [ ../modules/bgp-router-stage.nix ];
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
  bgp-router-stage-config =
    let
      lib = nixpkgs.lib;
      hardware = {
        fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
      };
      base = (mkLoadBalancer hardware).config;
      staged = ((mkLoadBalancer hardware).extendModules {
        modules = [ ../modules/bgp-router-stage.nix ];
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
  bgp-router-stage-runtime =
    nixpkgs.legacyPackages.${system}.testers.runNixOSTest {
      name = "bgp-router-stage-runtime";
      nodes.router = { lib, ... }: {
        imports = [
          ({ config, lib, ... }: import ../modules/bgp-router-stage.nix {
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
  api-endpoint =
    let
      lib = nixpkgs.lib;
      expected = "https://${vars.apiLoadBalancer.ip4}:${toString vars.apiEndpoint.port}";
      controlPlane = self.nixosConfigurations.k8s-control-1.config.services.kubernetes;
      activeHosts = builtins.attrNames vars.hosts;
      workerHosts = builtins.attrNames
        (lib.filterAttrs (_: host: host.role == "worker") vars.hosts);
      clientConfigs = map
        (name: self.nixosConfigurations.${name}.config.services.kubernetes)
        activeHosts;
      workerConfigs = map
        (name: self.nixosConfigurations.${name}.config.services.kubernetes)
        workerHosts;
    in
    assert controlPlane.masterAddress == vars.apiEndpoint.host;
    assert controlPlane.apiserverAddress == expected;
    assert self.nixosConfigurations.k8s-control-1.config.networking.hosts."127.0.0.2" == [ ];
    assert lib.hasInfix "${vars.hosts.k8s-control-1.ip4} k8s-control-1"
      self.nixosConfigurations.k8s-control-1.config.networking.extraHosts;
    assert lib.elem vars.apiLoadBalancer.ip4 controlPlane.apiserver.extraSANs;
    assert lib.all (kube: kube.apiserverAddress == expected) clientConfigs;
    assert lib.all (kube: kube.kubelet.kubeconfig.server == expected) workerConfigs;
    nixpkgs.legacyPackages.${system}.runCommand "api-endpoint" { } "touch $out";
  planned-control-plane-network =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          host = flakeHosts.${name};
          cfg = self.nixosConfigurations.${name}.config;
          iface = host.iface or vars.iface;
          hasRule = rule: lib.hasInfix rule cfg.networking.firewall.extraCommands;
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
          "iptables -t mangle -I nixos-fw-rpfilter 1 -i cilium_host -d ${vars.ciliumPods4} -m mark --mark 0x200/0xf00 -m socket --transparent -j RETURN"
          "ip6tables -t mangle -I nixos-fw-rpfilter 1 -i cilium_host -d ${vars.ciliumPods6} -m mark --mark 0x200/0xf00 -m socket --transparent -j RETURN"
          "iptables -t mangle -I nixos-fw-rpfilter 1 -i lxc+ -s ${vars.ciliumPods4} -d ${vars.ciliumPods4} -m mark --mark 0x200/0xf00 -m socket --transparent -j RETURN"
          "ip6tables -t mangle -I nixos-fw-rpfilter 1 -i lxc+ -s ${vars.ciliumPods6} -d ${vars.ciliumPods6} -m mark --mark 0x200/0xf00 -m socket --transparent -j RETURN"
          "ip6tables -t mangle -I nixos-fw-rpfilter 1 -i ${iface} -p tcp -m mark --mark 0x200/0xf00 -m socket --transparent -m rpfilter --loose -j RETURN"
        ]
        && lib.all (peerName:
          lib.hasInfix "${vars.plannedControlPlanes.${peerName}.ip4} ${peerName}"
            cfg.networking.extraHosts) (builtins.attrNames vars.plannedControlPlanes)
        && (host.role != "control-plane" || cfg.networking.hosts."127.0.0.2" == [ ]);
    in
    assert lib.all validNode (builtins.attrNames flakeHosts);
    nixpkgs.legacyPackages.${system}.runCommand "planned-control-plane-network" { } "touch $out";
  etcd-peer-preparation =
    let
       lib = nixpkgs.lib;
       current = (mkHost "k8s-control-1" vars.hosts.k8s-control-1).config;
       staged = self.nixosConfigurations.k8s-control-1.config;
       node = vars.hosts.k8s-control-1;
       rule = peer:
         "iptables -A nixos-fw -i ${node.iface or vars.iface} -s ${peer.ip4} -d ${node.ip4} -p tcp --dport 2380 -j nixos-fw-accept";
    in
    assert staged.services.etcd.listenPeerUrls == [
       "https://127.0.0.1:2380"
       "https://${node.ip4}:2380"
    ];
    assert staged.services.etcd.initialAdvertisePeerUrls == current.services.etcd.initialAdvertisePeerUrls;
    assert staged.services.etcd.initialCluster == current.services.etcd.initialCluster;
    assert staged.services.etcd.initialClusterState == current.services.etcd.initialClusterState;
    assert staged.services.etcd.listenClientUrls == current.services.etcd.listenClientUrls;
    assert staged.services.etcd.peerClientCertAuth;
    assert lib.all (peer: lib.hasInfix (rule peer) staged.networking.firewall.extraCommands)
       (builtins.attrValues vars.plannedControlPlanes);
    nixpkgs.legacyPackages.${system}.runCommand "etcd-peer-preparation" { } "touch $out";
  active-api-configurations =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          cfg = self.nixosConfigurations.${name}.config;
          kube = cfg.services.kubernetes;
          host = vars.plannedControlPlanes.${name};
          proxyEnabled = !(host.disableKubeProxy or false);
          localApi = "https://${host.ip4}:${toString vars.apiEndpoint.port}";
          enabled = [ "etcd" "kube-apiserver" "kube-controller-manager" "kube-scheduler" "kubelet" ]
            ++ lib.optional proxyEnabled "kube-proxy";
          apiCerts = [ "apiServer" "apiserverProxyClient" "apiserverKubeletClient" "apiserverEtcdClient" ];
          peerNames = [ vars.cfsslIssuerHost ]
            ++ builtins.filter (peer: peer <= name) (builtins.attrNames vars.plannedControlPlanes);
          peerHost = peer:
            if builtins.hasAttr peer vars.hosts then vars.hosts.${peer}
            else vars.plannedControlPlanes.${peer};
        in
        lib.all (service: cfg.systemd.services.${service}.enable) enabled
        && !cfg.systemd.services.cfssl.enable
        && !cfg.systemd.services.kube-addon-manager.enable
        && cfg.services.etcd.name == name
        && cfg.services.etcd.initialClusterState == "existing"
        && cfg.services.etcd.initialCluster == map
          (peer: "${peer}=https://${(peerHost peer).ip4}:2380") peerNames
        && cfg.services.etcd.listenPeerUrls == [ "https://127.0.0.1:2380" "https://${host.ip4}:2380" ]
        && cfg.services.etcd.initialAdvertisePeerUrls == [ "https://${host.ip4}:2380" ]
        && cfg.services.etcd.listenClientUrls == [ "https://127.0.0.1:2379" ]
        && cfg.services.etcd.clientCertAuth && cfg.services.etcd.peerClientCertAuth
        && kube.apiserver.extraOpts == "--endpoint-reconciler-type=lease"
        && kube.apiserver.bindAddress == host.ip4
        && kube.apiserver.advertiseAddress == host.ip4
        && kube.apiserver.etcd.servers == [ "https://etcd.local:2379" ]
        && kube.apiserver.etcd.certFile == kube.pki.certs.apiserverEtcdClient.cert
        && kube.controllerManager.leaderElect && kube.scheduler.leaderElect
        && kube.controllerManager.kubeconfig.server == localApi
        && kube.scheduler.kubeconfig.server == localApi
        && kube.kubelet.unschedulable
        && kube.kubelet.nodeIp == "${host.ip4},${host.ip6}"
        && kube.kubelet.kubeconfig.certFile == kube.pki.certs.kubeletClient.cert
        && kube.proxy.enable == proxyEnabled
        && (if proxyEnabled then
          kube.proxy.kubeconfig.certFile == kube.pki.certs.kubeProxyClient.cert
          && cfg.services.certmgr.specs.kubeProxyClient.action == "systemctl restart kube-proxy.service"
        else !cfg.systemd.services.kube-proxy.enable
          && !(builtins.hasAttr "kubeProxyClient" kube.pki.certs)
          && !(builtins.hasAttr "kubeProxyClient" cfg.services.certmgr.specs))
        && cfg.services.certmgr.specs.etcd.action == "systemctl restart etcd.service"
        && lib.all (cert: cfg.services.certmgr.specs.${cert}.action == "systemctl restart kube-apiserver.service") apiCerts
        && cfg.services.certmgr.specs.kubelet.action == "systemctl restart kubelet.service"
        && cfg.services.certmgr.specs.kubeletClient.action == "systemctl restart kubelet.service"
        && lib.all (service:
          lib.elem "kube-certmgr-bootstrap.service" cfg.systemd.services.${service}.requires)
          ([ "kube-apiserver" "kube-controller-manager" "kube-scheduler" "kubelet" ]
            ++ lib.optional proxyEnabled "kube-proxy");
    in
    assert lib.all validNode (builtins.attrNames vars.plannedControlPlanes);
    nixpkgs.legacyPackages.${system}.runCommand "active-api-configurations" { } "touch $out";
  etcd-peer-preparation-runtime =
    let
       pkgs = nixpkgs.legacyPackages.${system};
    in
    pkgs.testers.runNixOSTest {
       name = "etcd-peer-preparation";
       nodes.machine = { lib, pkgs, ... }: {
         environment.systemPackages = with pkgs; [ curl etcd iproute2 openssl ];
         networking.firewall.backend = "iptables";
         services.etcd = {
           enable = true;
           name = "k8s-control-1";
           listenClientUrls = [ "http://127.0.0.1:2379" ];
           advertiseClientUrls = [ "http://127.0.0.1:2379" ];
           listenPeerUrls = [ "https://127.0.0.1:2380" ];
           initialAdvertisePeerUrls = [ "https://localhost:2380" ];
           initialCluster = [ "k8s-control-1=https://localhost:2380" ];
           peerClientCertAuth = true;
           peerTrustedCaFile = "/run/etcd-test/cert.pem";
           peerCertFile = "/run/etcd-test/cert.pem";
           peerKeyFile = "/run/etcd-test/key.pem";
         };
         systemd.services.etcd.wantedBy = lib.mkForce [ ];
         specialisation.peer.configuration = {
           _module.args = {
             name = lib.mkForce "k8s-control-1";
             host = { ip4 = "192.0.2.1"; iface = "etcd-test"; };
             vars = {
               cfsslIssuerHost = "k8s-control-1";
               iface = "etcd-test";
               plannedControlPlanes = {
                 k8s-control-2.ip4 = "192.0.2.2";
                 k8s-control-3.ip4 = "192.0.2.3";
               };
             };
           };
           imports = [ ../modules/etcd-peer-preparation.nix ];
         };
       };
       testScript = ''
         machine.start()
         machine.succeed("set -e; ip netns add etcd-peer; ip link add etcd-test type veth peer name peer-test; ip link set peer-test netns etcd-peer; ip addr add 192.0.2.1/24 dev etcd-test; ip link set etcd-test up; ip -n etcd-peer link set lo up; ip -n etcd-peer addr add 192.0.2.2/24 dev peer-test; ip -n etcd-peer addr add 192.0.2.3/24 dev peer-test; ip -n etcd-peer addr add 192.0.2.4/24 dev peer-test; ip -n etcd-peer link set peer-test up")
         machine.succeed("set -e; mkdir -m 755 /run/etcd-test; openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost -addext 'subjectAltName=DNS:localhost,IP:127.0.0.1,IP:192.0.2.1,IP:192.0.2.2,IP:192.0.2.3,IP:192.0.2.4' -addext 'extendedKeyUsage=serverAuth,clientAuth' -keyout /run/etcd-test/key.pem -out /run/etcd-test/cert.pem >/dev/null 2>&1; chown etcd:etcd /run/etcd-test/key.pem")
         machine.succeed("systemctl start etcd.service")
         machine.wait_until_succeeds("etcdctl --endpoints=http://127.0.0.1:2379 endpoint health", timeout=180)
         machine.succeed("etcdctl --endpoints=http://127.0.0.1:2379 put /peer-preparation-test preserved")
         machine.fail("ip netns exec etcd-peer curl --http1.1 --noproxy '*' --interface 192.0.2.2 --connect-timeout 2 --max-time 5 --cacert /run/etcd-test/cert.pem --cert /run/etcd-test/cert.pem --key /run/etcd-test/key.pem https://192.0.2.1:2380/")
         machine.succeed("/run/current-system/specialisation/peer/bin/switch-to-configuration test", timeout=240)
         machine.wait_until_succeeds("etcdctl --endpoints=http://127.0.0.1:2379 endpoint health", timeout=180)
         machine.succeed("etcdctl --endpoints=http://127.0.0.1:2379 get /peer-preparation-test --print-value-only | grep -Fx preserved")
         for source in ["192.0.2.2", "192.0.2.3"]:
             status, output = machine.execute(f"ip netns exec etcd-peer curl --verbose --http1.1 --noproxy '*' --interface {source} --connect-timeout 5 --max-time 20 --cacert /run/etcd-test/cert.pem --cert /run/etcd-test/cert.pem --key /run/etcd-test/key.pem https://192.0.2.1:2380/ 2>&1")
             if status:
                 print(output)
                 print(machine.succeed("ip -br address; ip -n etcd-peer -br address; ip route get 192.0.2.2; iptables -nvL nixos-fw -x; iptables -t mangle -nvL nixos-fw-rpfilter -x"))
                 raise Exception("Allowed etcd peer could not connect")
         status, output = machine.execute("ip netns exec etcd-peer curl --http1.1 --noproxy '*' --interface 192.0.2.4 --connect-timeout 5 --max-time 10 --cacert /run/etcd-test/cert.pem --cert /run/etcd-test/cert.pem --key /run/etcd-test/key.pem https://192.0.2.1:2380/ 2>&1")
         assert status == 28 and "Connection timed out" in output, output
         machine.succeed("iptables -I nixos-fw 1 -i etcd-test -s 192.0.2.4 -d 192.0.2.1 -p tcp --dport 2380 -j nixos-fw-accept")
         machine.succeed("ip netns exec etcd-peer curl --http1.1 --noproxy '*' --interface 192.0.2.4 --connect-timeout 5 --max-time 20 --cacert /run/etcd-test/cert.pem --cert /run/etcd-test/cert.pem --key /run/etcd-test/key.pem https://192.0.2.1:2380/")
         machine.succeed("iptables -D nixos-fw -i etcd-test -s 192.0.2.4 -d 192.0.2.1 -p tcp --dport 2380 -j nixos-fw-accept")
         machine.fail("ip netns exec etcd-peer curl --http1.1 --noproxy '*' --interface 192.0.2.2 --connect-timeout 5 --max-time 10 --cacert /run/etcd-test/cert.pem https://192.0.2.1:2380/")
       '';
    };
  etcd-learner-migration =
    let
      pkgs = nixpkgs.legacyPackages.${system};
    in
    pkgs.testers.runNixOSTest {
      name = "etcd-learner-migration";
      nodes.machine = { pkgs, ... }: {
        environment.systemPackages = with pkgs; [ etcd openssl ];
      };
      testScript = ''
        machine.start()
        machine.succeed("bash ${./etcd-learner-migration.sh}", timeout=900)
      '';
    };
  planned-control-plane-pki =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          cfg = self.nixosConfigurations.${name}.config;
          kube = cfg.services.kubernetes;
          specs = cfg.services.certmgr.specs;
          disabled = [ "cfssl" "kube-addon-manager" ];
          validSpec = spec:
            spec.authority.remote == "https://${vars.cfsslIssuerHost}:${toString cfg.services.cfssl.port}"
            && spec.authority.root_ca == kube.caFile
            && spec.authority.auth_key_file == "${kube.secretsPath}/apitoken.secret";
        in
        lib.all (service: !cfg.systemd.services.${service}.enable) disabled
        && !cfg.services.cfssl.enable
        && !kube.easyCerts
        && kube.pki.enable
        && !kube.pki.pkiTrustOnBootstrap
        && lib.all validSpec (builtins.attrValues specs)
        && specs.kubeletClient.request.CN == "system:node:${name}"
        && lib.elem vars.plannedControlPlanes.${name}.ip4 specs.apiServer.request.hosts
        && lib.elem vars.plannedControlPlanes.${name}.ip6 specs.apiServer.request.hosts
        && lib.elem vars.apiEndpoint.host specs.apiServer.request.hosts
        && lib.elem vars.apiLoadBalancer.ip4 specs.apiServer.request.hosts
        && lib.elem vars.plannedControlPlanes.${name}.ip4 specs.etcd.request.hosts
        && kube.apiserver.etcd.servers == [ "https://etcd.local:2379" ]
        && cfg.services.etcd.listenClientUrls == [ "https://127.0.0.1:2379" ]
        && !(builtins.hasAttr "serviceAccount" specs)
        && kube.apiserver.serviceAccountKeyFile == kube.pki.certs.serviceAccount.key
        && kube.apiserver.serviceAccountSigningKeyFile == kube.pki.certs.serviceAccount.key
        && builtins.elem "kube-certmgr-bootstrap.service" cfg.systemd.services.certmgr.requires
        && cfg.systemd.services.kube-certmgr-bootstrap.serviceConfig.Type == "oneshot"
        && cfg.systemd.services.kube-certmgr-bootstrap.serviceConfig.RemainAfterExit
        && lib.hasInfix (builtins.unsafeDiscardStringContext "${../pki/kubernetes-ca.pem}") cfg.systemd.services.kube-certmgr-bootstrap.script
        && lib.hasInfix (builtins.unsafeDiscardStringContext "${../pki/service-account-public.pem}") cfg.systemd.services.kube-certmgr-bootstrap.script
        && lib.hasInfix "Missing CFSSL token" cfg.systemd.services.kube-certmgr-bootstrap.script
        && lib.hasInfix "Missing service-account signing key" cfg.systemd.services.kube-certmgr-bootstrap.script;
    in
    assert lib.all validNode (builtins.attrNames vars.plannedControlPlanes);
    nixpkgs.legacyPackages.${system}.runCommand "planned-control-plane-pki" { } "touch $out";
  pki-renewal =
    let
      pkgs = nixpkgs.legacyPackages.${system};
      spec = pkgs.writeText "pki-test-spec.json"
        (builtins.toJSON self.nixosConfigurations.k8s-control-2.config.services.certmgr.specs.kubeletClient);
      bootstrap = pkgs.writeShellScript "pki-bootstrap-test"
        self.nixosConfigurations.k8s-control-2.config.systemd.services.kube-certmgr-bootstrap.script;
    in
    pkgs.testers.runNixOSTest {
      name = "pki-renewal";
      nodes.machine = { pkgs, ... }: {
        environment.systemPackages = with pkgs; [ openssl cfssl certmgr jq curl python3 ];
      };
      testScript = ''
        machine.start()
        machine.succeed("env spec=${spec} TMPDIR=/tmp bash ${./pki-renewal.sh}")
        machine.succeed("! ${bootstrap} > /tmp/bootstrap.log 2>&1 && grep -F 'Missing CFSSL token.' /tmp/bootstrap.log")
        machine.succeed("mkdir -p /var/lib/kubernetes/secrets; printf 0123456789abcdef0123456789abcdef > /var/lib/kubernetes/secrets/apitoken.secret; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out /var/lib/kubernetes/secrets/service-account-key.pem >/dev/null 2>&1")
        machine.succeed("! ${bootstrap} > /tmp/bootstrap.log 2>&1 && grep -F 'Service-account signing key does not match' /tmp/bootstrap.log")
        machine.succeed("mv /var/lib/kubernetes/secrets/apitoken.secret /tmp/token; ln -s /tmp/token /var/lib/kubernetes/secrets/apitoken.secret")
        machine.succeed("! ${bootstrap} > /tmp/bootstrap.log 2>&1 && grep -F 'PKI secrets must be regular files.' /tmp/bootstrap.log")
        machine.succeed("test ! -e /var/lib/kubernetes/secrets/ca.pem")
      '';
    };
  easy-certs-specs =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          cfg = self.nixosConfigurations.${name}.config;
          managedCerts = if cfg.services.kubernetes.apiserver.enable then
            builtins.removeAttrs cfg.services.kubernetes.pki.certs [ "serviceAccount" ]
          else cfg.services.kubernetes.pki.certs;
          validCert = certName:
            let
              cert = cfg.services.kubernetes.pki.certs.${certName};
              request = cfg.services.certmgr.specs.${certName}.request;
            in
            request.CN == cert.CN
            && request.hosts == lib.optional (!lib.hasPrefix "system:" cert.CN) cert.CN ++ cert.hosts;
        in
        lib.all validCert (builtins.attrNames managedCerts)
        && (!cfg.services.kubernetes.apiserver.enable || (
          !(builtins.hasAttr "serviceAccount" cfg.services.certmgr.specs)
          && cfg.services.kubernetes.apiserver.serviceAccountKeyFile
            == cfg.services.kubernetes.pki.certs.serviceAccount.key
          && cfg.services.kubernetes.apiserver.serviceAccountSigningKeyFile
            == cfg.services.kubernetes.pki.certs.serviceAccount.key
        ));
    in
    assert lib.all validNode (builtins.attrNames flakeHosts);
    nixpkgs.legacyPackages.${system}.runCommand "easy-certs-specs" { } "touch $out";
}
