{ self, nixpkgs, system, vars, flakeHosts, lb, mkHost, mkActiveHost, mkLoadBalancer }:

{
  nfs-client-stage-workers =
    let
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};
      validNode = name:
        let
          baseline = self.nixosConfigurations.${name}.config;
          target = self.nixosConfigurations."nfs-client-stage-${name}".config;
        in
        !(baseline.boot.supportedFilesystems.nfs or false)
        && (target.boot.supportedFilesystems.nfs or false)
        && lib.any (package: package.name == pkgs.nfs-utils.name) target.system.fsPackages
        && target.services.kubernetes.kubelet.nodeIp == baseline.services.kubernetes.kubelet.nodeIp
        && target.services.kubernetes.kubelet.kubeconfig.server == baseline.services.kubernetes.kubelet.kubeconfig.server
        && target.networking.firewall.extraCommands == baseline.networking.firewall.extraCommands
        && target.networking.firewall.allowedTCPPorts == baseline.networking.firewall.allowedTCPPorts
        && target.networking.firewall.allowedUDPPorts == baseline.networking.firewall.allowedUDPPorts;
    in
    assert lib.all validNode [ "k8s-worker-1" "k8s-worker-2" ];
    pkgs.runCommand "nfs-client-stage-workers" { } "touch $out";
  prometheus-storage-stage-worker =
    let
      lib = nixpkgs.lib;
      baseline = self.nixosConfigurations.nfs-client-stage-k8s-worker-1.config;
      target = self.nixosConfigurations.prometheus-storage-stage-k8s-worker-1.config;
      disk = target.fileSystems."/srv/prometheus";
    in
    assert !(builtins.hasAttr "/srv/prometheus" baseline.fileSystems);
    assert disk.device == "/dev/disk/by-uuid/9fa5e1e2-0f21-4ebe-809a-dffcdc3d42ac";
    assert disk.fsType == "ext4";
    assert lib.elem "nofail" disk.options;
    assert disk.device != target.fileSystems."/".device;
    assert target.boot.supportedFilesystems.nfs;
    assert target.services.kubernetes.kubelet.nodeIp == baseline.services.kubernetes.kubelet.nodeIp;
    nixpkgs.legacyPackages.${system}.runCommand "prometheus-storage-stage-worker" { } "touch $out";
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
          modules = [ ../../modules/kubernetes/etcd-peer-preparation.nix ];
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
}
