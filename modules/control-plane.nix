{ config, lib, pkgs, vars, host, ... }:
let
  c = vars.control;
  svc = "${vars.svc4},${vars.svc6}";
in
{
  environment.systemPackages = [ pkgs.kubectl pkgs.kubernetes-helm ];

  sops.age.keyFile = "/var/lib/sops-nix/key.txt";

  services.kubernetes = {
    package = pkgs.kubernetes;
    roles = [ "master" ];
    masterAddress = c.name;
    apiserverAddress = "https://${c.ip4}:6443";
    # Lab convenience only; replace with proper PKI before production.
    easyCerts = true;
    clusterCidr = "${vars.pods4},${vars.pods6}";

    apiserver = {
      bindAddress = c.ip4;
      advertiseAddress = c.ip4;
      securePort = 6443;
      serviceClusterIpRange = svc;
      runtimeConfig = "";
      allowPrivileged = true;
      extraSANs = [ c.name c.ip4 c.ip6 vars.svcApi6 ];
    };

    controllerManager.extraOpts =
      "--service-cluster-ip-range=${svc} --node-cidr-mask-size-ipv4=24 --node-cidr-mask-size-ipv6=64";

    kubelet = {
      address = c.ip4;
      nodeIp = "${c.ip4},${c.ip6}";
      clusterDns = [ vars.dns4 ];
      unschedulable = true;
    };

    # CoreDNS is rendered and delivered by Flux (clusters/).
    addons.dns.enable = false;
  };

  services.cfssl.address = lib.mkForce c.ip4;

  assertions = [{
    assertion = config.services.kubernetes.package.version == vars.k8sVersion;
    message = "Targets Kubernetes ${vars.k8sVersion}; review before changing the package version.";
  }];
}
