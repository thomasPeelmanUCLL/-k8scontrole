{ config, lib, name, vars, host, ... }:
let
  iface = host.iface or vars.iface;
  peers = builtins.attrValues vars.additionalControlPlanes;
in
{
  assertions = [
    {
      assertion = name == vars.cfsslIssuerHost && config.services.etcd.enable;
      message = "etcd peer preparation is only for the existing issuer and etcd member.";
    }
    {
      assertion = config.networking.firewall.backend == "iptables";
      message = "etcd peer preparation requires the iptables firewall backend.";
    }
  ];

  services.etcd.listenPeerUrls = lib.mkForce [
    "https://127.0.0.1:2380"
    "https://${host.ip4}:2380"
  ];

  networking.firewall.extraCommands = lib.concatMapStringsSep "\n" (peer: ''
    iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -d ${host.ip4} -p tcp --dport 2380 -j nixos-fw-accept
  '') peers;
}
