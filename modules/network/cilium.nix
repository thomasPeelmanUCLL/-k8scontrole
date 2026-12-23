{ lib, vars, ... }:
{
  imports = [ ./cilium-network.nix ];

  networking.firewall.trustedInterfaces = [ "lxc+" ];

  services.kubernetes.clusterCidr = lib.mkForce "${vars.ciliumPods4},${vars.ciliumPods6}";
  # Existing node PodCIDRs remain allocated from the original ranges.
  services.kubernetes.controllerManager.clusterCidr = lib.mkForce "${vars.pods4},${vars.pods6}";
}
