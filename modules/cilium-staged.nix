{ host, lib, vars, ... }:
let
  peers = builtins.attrValues vars.hosts;
  iface = host.iface or vars.iface;

  ipv4TunnelRules = lib.concatMapStringsSep "\n" (peer: ''
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p udp --dport 8473 -j nixos-fw-accept
  '') peers;

  ipv6TunnelRules = lib.concatMapStringsSep "\n" (peer: ''
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p udp --dport 8473 -j nixos-fw-accept
  '') peers;
in
{
  imports = [ ./calico.nix ];

  # Keep the migration tunnel restricted to the known node addresses.
  networking.firewall.extraCommands = ''
    ${ipv4TunnelRules}
    ${ipv6TunnelRules}
  '';
}
