{ config, lib, vars, host, ... }:
let
  iface = host.iface or vars.iface;
  controlPlanes = lib.filterAttrs (_: node: node.role == "control-plane") vars.hosts
    // lib.genAttrs config.k8scontrole.apiExtraControlPlanes
      (name: vars.plannedControlPlanes.${name});
  gatewayNodes = vars.hosts // vars.plannedControlPlanes;
in
{
  options.k8scontrole.apiExtraControlPlanes = lib.mkOption {
    type = lib.types.listOf (lib.types.enum (builtins.attrNames vars.plannedControlPlanes));
    default = [ ];
    description = "Additional control-plane API backends enabled on this load balancer.";
  };
  options.k8scontrole.gatewayHttpProxy = lib.mkEnableOption
    "the staged IPv6 HTTP proxy to the observed Gateway NodePort";
  options.k8scontrole.gatewayVipHttpProxy = lib.mkEnableOption
    "the IPv4 HTTP test proxy to the BGP Gateway address";

  config = {
  services.haproxy = {
    enable = true;
    config = ''
      defaults
        mode tcp
        timeout connect 5s
        timeout client 1h
        timeout server 1h

      frontend kubernetes_api
        bind ${host.ip4}:${toString vars.apiEndpoint.port}
        default_backend control_planes

      backend control_planes
        balance roundrobin
        ${lib.concatStringsSep "\n  " (lib.mapAttrsToList
          (name: node: "server ${name} ${node.ip4}:${toString vars.apiEndpoint.port} check")
          controlPlanes)}
    '' + lib.optionalString config.k8scontrole.gatewayHttpProxy ''

      frontend gateway_http
        bind [${host.ip6}]:80 v6only
        default_backend gateway_http_nodes

      backend gateway_http_nodes
        balance roundrobin
        ${lib.concatStringsSep "\n  " (lib.mapAttrsToList
          (name: node: "server ${name} ${node.ip4}:32284 check")
          gatewayNodes)}
    '' + lib.optionalString config.k8scontrole.gatewayVipHttpProxy ''

      frontend gateway_vip_http
        bind ${host.ip4}:18080
        default_backend gateway_vip

      backend gateway_vip
        server shared_gateway 198.18.0.1:80 check
    '';
  };

  systemd.network.networks."10-${iface}".linkConfig.RequiredFamilyForOnline = "ipv4";
  systemd.services.haproxy = {
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    reloadTriggers = [ config.environment.etc."haproxy.cfg".source ];
    serviceConfig.RestartSec = 10;
    unitConfig.StartLimitIntervalSec = 0;
  };

  assertions = [
    {
      assertion = config.networking.firewall.backend == "iptables";
      message = "The load-balancer source restriction requires the iptables firewall backend.";
    }
    {
      assertion = controlPlanes != { };
      message = "The load balancer requires at least one active control-plane backend.";
    }
    {
      assertion = !config.k8scontrole.gatewayVipHttpProxy
        || (config.k8scontrole.bgpGatewayRouting or false);
      message = "The Gateway VIP proxy requires BGP Gateway routing.";
    }
  ];

  networking.firewall.allowedTCPPorts =
    lib.optionals config.k8scontrole.gatewayVipHttpProxy [ 18080 ];
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -i ${iface} -s ${vars.apiLoadBalancer.allowedIPv4} -d ${host.ip4} -p tcp --dport ${toString vars.apiEndpoint.port} -j nixos-fw-accept
  '';
  };
}
