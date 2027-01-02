{ config, lib, vars, host, name, ... }:
let
  peers = builtins.attrValues vars.hosts;
  controlPlanes = builtins.attrValues
    (lib.filterAttrs (_: peer: peer.role == "control-plane") vars.hosts)
    ++ builtins.attrValues vars.additionalControlPlanes;
  iface = host.iface or vars.iface;

  kubeletRules = lib.concatMapStringsSep "\n" (peer: ''
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 10250 -j nixos-fw-accept
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p tcp --dport 10250 -j nixos-fw-accept
  '') controlPlanes;

  controlPlaneRules = lib.optionalString (host.role == "control-plane")
    (lib.concatMapStringsSep "\n" (peer: ''
      iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 6443 -j nixos-fw-accept
      iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 8888 -j nixos-fw-accept
    '') peers);
  additionalIssuerRules = lib.optionalString (name == vars.cfsslIssuerHost)
    (lib.concatMapStringsSep "\n" (peer: ''
      iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 8888 -j nixos-fw-accept
    '') (builtins.attrValues vars.additionalControlPlanes));
  additionalApiRules = lib.optionalString (host.role == "control-plane")
    (lib.concatMapStringsSep "\n" (peer: ''
      iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 6443 -j nixos-fw-accept
    '') (builtins.attrValues vars.additionalControlPlanes));
in
{
  # Cilium overlay routing is asymmetric; retain reverse-path source validation
  # without requiring the return route to use the packet's ingress interface.
  networking.firewall.checkReversePath = "loose";

  assertions = [{
    assertion = config.networking.firewall.backend == "iptables";
    message = "Source-specific Kubernetes firewall rules require the iptables backend.";
  }];

  networking.firewall.extraCommands = ''
    ${kubeletRules}
    ${controlPlaneRules}
    ${additionalIssuerRules}
    ${additionalApiRules}
    ${lib.optionalString (host.role == "control-plane") ''
      iptables -A nixos-fw -i ${iface} -s ${vars.apiLoadBalancer.ip4} -p tcp --dport 6443 -j nixos-fw-accept
    ''}
  '';
}
