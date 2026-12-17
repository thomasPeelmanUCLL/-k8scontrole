{ host, lib, vars, ... }:
let
  peers = builtins.attrValues (vars.hosts // vars.plannedControlPlanes);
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

    # Cilium marks transparent proxy replies before NixOS checks --validmark.
    iptables -t mangle -I nixos-fw-rpfilter 1 -i cilium_host -d ${vars.ciliumPods4} -m mark --mark 0x200/0xf00 -m socket --transparent -j RETURN
    ip6tables -t mangle -I nixos-fw-rpfilter 1 -i cilium_host -d ${vars.ciliumPods6} -m mark --mark 0x200/0xf00 -m socket --transparent -j RETURN
    iptables -t mangle -I nixos-fw-rpfilter 1 -i lxc+ -s ${vars.ciliumPods4} -d ${vars.ciliumPods4} -m mark --mark 0x200/0xf00 -m socket --transparent -j RETURN
    ip6tables -t mangle -I nixos-fw-rpfilter 1 -i lxc+ -s ${vars.ciliumPods6} -d ${vars.ciliumPods6} -m mark --mark 0x200/0xf00 -m socket --transparent -j RETURN

    # Validate proxy traffic's source route without its Cilium routing mark.
    ip6tables -t mangle -I nixos-fw-rpfilter 1 -i ${iface} -p tcp -m mark --mark 0x200/0xf00 -m socket --transparent -m rpfilter --loose -j RETURN
  '';
}
