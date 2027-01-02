{ host, lib, vars, ... }:
let
  peers = builtins.attrValues (vars.hosts // vars.additionalControlPlanes);
  iface = host.iface or vars.iface;

  ipv4CiliumRules = lib.concatMapStringsSep "\n" (peer: ''
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p udp --dport 8473 -j nixos-fw-accept
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -p tcp --dport 4240 -j nixos-fw-accept
  '') peers;

  ipv6CiliumRules = lib.concatMapStringsSep "\n" (peer: ''
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p udp --dport 8473 -j nixos-fw-accept
    ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -p tcp --dport 4240 -j nixos-fw-accept
  '') peers;
in
{
  imports = [ ./cni-host.nix ];

  # Restrict the tunnel and health checks to known nodes.
  networking.firewall.extraCommands = ''
    ${ipv4CiliumRules}
    ${ipv6CiliumRules}

    # Validate proxy-marked traffic's source route without the Cilium routing mark.
    iptables -t mangle -I nixos-fw-rpfilter 1 -m mark --mark 0x200/0xf00 -m rpfilter --loose -j RETURN
    ip6tables -t mangle -I nixos-fw-rpfilter 1 -m mark --mark 0x200/0xf00 -m rpfilter --loose -j RETURN
  '';
}
