{ config, lib, vars, host, ... }:
let
  peers = builtins.attrValues vars.hosts;
  controlPlanes = builtins.attrValues
    (lib.filterAttrs (_: peer: peer.role == "control-plane") vars.hosts);
  iface = host.iface or vars.iface;

  ipv4PeerRules = lib.concatMapStringsSep "\n" (peer: ''
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 5473 -j nixos-fw-accept
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p udp --dport 4789 -j nixos-fw-accept
  '') peers;

  ipv6PeerRules = lib.concatMapStringsSep "\n" (peer: ''
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p tcp --dport 5473 -j nixos-fw-accept
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p udp --dport 4789 -j nixos-fw-accept
  '') peers;

  kubeletRules = lib.concatMapStringsSep "\n" (peer: ''
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 10250 -j nixos-fw-accept
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p tcp --dport 10250 -j nixos-fw-accept
  '') controlPlanes;

  controlPlaneRules = lib.optionalString (host.role == "control-plane")
    (lib.concatMapStringsSep "\n" (peer: ''
      iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 6443 -j nixos-fw-accept
      iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 8888 -j nixos-fw-accept
    '') peers);
in
{
  assertions = [{
    assertion = config.networking.firewall.backend == "iptables";
    message = "Source-specific Kubernetes firewall rules require the iptables backend.";
  }];

  networking.firewall.extraCommands = ''
    ${ipv4PeerRules}
    ${ipv6PeerRules}
    ${kubeletRules}
    ${controlPlaneRules}
  '';
}
