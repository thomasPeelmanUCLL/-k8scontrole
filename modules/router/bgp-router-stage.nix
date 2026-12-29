{ config, host, lib, name, vars, ... }:
let
  iface = host.iface or vars.iface;
  peers = builtins.attrValues (vars.hosts // vars.plannedControlPlanes);
  routerAsn = toString vars.bgp.routerAsn;
  nodeAsn = toString vars.bgp.nodeAsn;
  neighbor = ip: " neighbor ${ip} remote-as ${nodeAsn}\n";
  addressFamily = inboundMap: ip:
    "  neighbor ${ip} activate\n"
    + "  neighbor ${ip} route-map ${inboundMap} in\n"
    + "  neighbor ${ip} route-map STAGE-DENY out\n";
  ipv4Inbound = if config.k8scontrole.bgpLabImport then "BGP-LAB-IN" else "STAGE-DENY";
  labRouteMap = lib.optionalString config.k8scontrole.bgpLabImport (
    "\nip prefix-list BGP-LAB-ONLY seq 10 permit 198.18.0.1/32"
    + "\nroute-map BGP-LAB-IN permit 10"
    + "\n match ip address prefix-list BGP-LAB-ONLY"
  );
in
{
  options.k8scontrole.bgpLabImport = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Accept the isolated BGP test prefix into FRR without installing routes.";
  };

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
      bgpd.extraOptions = [ "-n" ];
      config = ''
        route-map STAGE-DENY deny 10${labRouteMap}
        !
        router bgp ${routerAsn}
         bgp router-id ${host.ip4}
         no bgp default ipv4-unicast
        ${lib.concatMapStrings (peer: neighbor peer.ip4 + neighbor peer.ip6) peers}
         address-family ipv4 unicast
        ${lib.concatMapStrings (peer: addressFamily ipv4Inbound peer.ip4) peers}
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
