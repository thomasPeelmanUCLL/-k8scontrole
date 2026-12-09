{ config, lib, pkgs, vars, host, ... }:
let
  api = "https://${vars.control.ip4}:6443";
in
{
  sops.age.keyFile = "/var/lib/sops-nix/k8s-worker-1-key.txt";

  services.kubernetes = {
    package = pkgs.kubernetes;
    roles = [ "node" ];
    masterAddress = vars.control.name;
    apiserverAddress = api;
    easyCerts = true;
    clusterCidr = "${vars.pods4},${vars.pods6}";

    kubelet = {
      nodeIp = "${host.ip4},${host.ip6}";
      clusterDns = [ vars.dns4 ];
      kubeconfig.server = api;
    };

    addons.dns.enable = false;
  };

  # Join once per node (token from the control node):
  #   echo <TOKEN> | sudo nixos-kubernetes-node-join

  assertions = [{
    assertion = config.services.kubernetes.package.version == vars.k8sVersion;
    message = "Targets Kubernetes ${vars.k8sVersion}; review before changing the package version.";
  }];
}
