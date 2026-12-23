{ config, lib, pkgs, vars, host, name, ... }:
let
  endpoint = vars.apiEndpoint;
  api = "https://${endpoint.address}:${toString endpoint.port}";
in
{
  sops.age.keyFile = "/var/lib/sops-nix/${name}-key.txt";

  services.kubernetes = {
    package = pkgs.kubernetes;
    roles = [ "node" ];
    masterAddress = endpoint.host;
    apiserverAddress = api;
    easyCerts = true;
    clusterCidr = "${vars.pods4},${vars.pods6}";
    proxy.enable = lib.mkIf (host.disableKubeProxy or false) (lib.mkForce false);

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
