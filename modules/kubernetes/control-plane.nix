{ config, lib, pkgs, vars, host, name, ... }:
let
  api = vars.apiEndpoint;
  iface = host.iface or vars.iface;
  svc = "${vars.svc4},${vars.svc6}";
in
{
  imports = [ ./stable-service-account.nix ];

  environment.systemPackages = [ pkgs.kubectl pkgs.kubernetes-helm ];

  sops.age.keyFile = "/var/lib/sops-nix/key.txt";

  networking.hosts."127.0.0.2" = lib.mkForce [ ];

  services.kubernetes = {
    package = pkgs.kubernetes;
    roles = [ "master" ];
    masterAddress = api.host;
    apiserverAddress = "https://${api.address}:${toString api.port}";
    easyCerts = false;
    caFile = "${config.services.kubernetes.secretsPath}/ca.pem";
    pki.enable = true;
    clusterCidr = "${vars.pods4},${vars.pods6}";
    proxy.enable = lib.mkIf (host.disableKubeProxy or false) (lib.mkForce false);

    apiserver = {
      bindAddress = host.ip4;
      advertiseAddress = host.ip4;
      securePort = api.port;
      serviceClusterIpRange = svc;
      runtimeConfig = "";
      allowPrivileged = true;
      extraSANs = lib.unique [
        api.host api.address name host.ip4 host.ip6 vars.svcApi6 vars.apiLoadBalancer.ip4
      ];
    };

    controllerManager.extraOpts =
      "--service-cluster-ip-range=${svc} --node-cidr-mask-size-ipv4=24 --node-cidr-mask-size-ipv6=64";

    kubelet = {
      address = host.ip4;
      nodeIp = "${host.ip4},${host.ip6}";
      clusterDns = [ vars.dns4 ];
      unschedulable = true;
    };

    # CoreDNS is rendered and delivered by Flux (clusters/).
    addons.dns.enable = false;
  };

  services.cfssl.address = lib.mkForce host.ip4;

  systemd.network.networks."10-${iface}".linkConfig.RequiredFamilyForOnline = "ipv4";
  systemd.services.cfssl = {
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig.RestartSec = 10;
    unitConfig.StartLimitIntervalSec = 0;
  };

  assertions = [
    {
      assertion = !config.services.kubernetes.easyCerts && config.services.kubernetes.pki.enable;
      message = "Control-plane nodes must use the shared-CA PKI configuration, not easyCerts.";
    }
    {
      assertion = config.services.kubernetes.package.version == vars.k8sVersion;
      message = "Targets Kubernetes ${vars.k8sVersion}; review before changing the package version.";
    }
  ];
}
