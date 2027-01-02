{ config, host, lib, name, vars, ... }:
let
  iface = host.iface or vars.iface;
  peers = builtins.attrValues (vars.hosts // vars.additionalControlPlanes);
  routerAsn = toString vars.bgp.routerAsn;
  nodeAsn = toString vars.bgp.nodeAsn;
  neighbor = ip: " neighbor ${ip} remote-as ${nodeAsn}\n";
  addressFamily = inboundMap: ip:
    "  neighbor ${ip} activate\n"
    + "  neighbor ${ip} route-map ${inboundMap} in\n"
    + "  neighbor ${ip} route-map STAGE-DENY out\n";
  gatewayRouting = config.k8scontrole.bgpGatewayRouting;
in
{
  options.k8scontrole.bgpGatewayRouting = lib.mkEnableOption
    "IPv4 BGP routing for the shared Gateway Service address";

  config = {
    assertions = [
      {
        assertion = name == vars.apiLoadBalancer.name;
        message = "The BGP router stage is only for the API load-balancer host.";
      }
      {
        assertion = config.networking.firewall.backend == "iptables";
        message = "BGP peer restrictions require the iptables firewall backend.";
      }
    ];

    services.frr = {
      bgpd.enable = true;
      bgpd.extraOptions = lib.optionals (!gatewayRouting) [ "-n" ];
      config = ''
        route-map STAGE-DENY deny 10
        ${lib.optionalString gatewayRouting ''
          ip prefix-list GATEWAY-VIP seq 10 permit 198.18.0.1/32
          route-map GATEWAY-VIP-IN permit 10
           match ip address prefix-list GATEWAY-VIP
        ''}
        !
        router bgp ${routerAsn}
         bgp router-id ${host.ip4}
         no bgp default ipv4-unicast
        ${lib.concatMapStrings (peer: neighbor peer.ip4 + neighbor peer.ip6) peers}
         address-family ipv4 unicast
        ${lib.optionalString gatewayRouting "  maximum-paths 5\n"}
        ${lib.concatMapStrings (peer: addressFamily (if gatewayRouting then "GATEWAY-VIP-IN" else "STAGE-DENY") peer.ip4) peers}
         exit-address-family
         address-family ipv6 unicast
        ${lib.concatMapStrings (peer: addressFamily "STAGE-DENY" peer.ip6) peers}
         exit-address-family
      '';
    };

    networking.firewall.extraCommands = lib.concatMapStringsSep "\n" (peer: ''
      iptables -A nixos-fw -i ${iface} -s ${peer.ip4} -d ${host.ip4} -p tcp --dport 179 -j nixos-fw-accept
      ip6tables -A nixos-fw -i ${iface} -s ${peer.ip6} -d ${host.ip6} -p tcp --dport 179 -j nixos-fw-accept
    '') peers;
  };
}
