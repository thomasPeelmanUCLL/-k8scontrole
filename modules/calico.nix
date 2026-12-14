{ host, lib, vars, ... }:
let
  peers = builtins.attrValues vars.hosts;
  iface = host.iface or vars.iface;
  peerRules = lib.concatMapStringsSep "\n" (peer: ''
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 5473 -j nixos-fw-accept
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p udp --dport 4789 -j nixos-fw-accept
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p tcp --dport 5473 -j nixos-fw-accept
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p udp --dport 4789 -j nixos-fw-accept
  '') peers;
in
{
  imports = [ ./cni-host.nix ];

  networking.firewall.extraCommands = peerRules;
  # Preserve pod-to-host access for Kubernetes services. Apply Calico host
  # endpoint policy separately before tightening this trust boundary.
  networking.firewall.trustedInterfaces = [ "cali+" ];
}
