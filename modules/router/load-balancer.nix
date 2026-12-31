{ config, lib, pkgs, vars, host, ... }:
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
  options.k8scontrole.gatewayVipProtocolTest = lib.mkEnableOption
    "the IPv4 TCP and UDP test proxies to the BGP Gateway address";
  options.k8scontrole.gatewayVipIpv6HttpTest = lib.mkEnableOption
    "the IPv6 HTTP test proxy to the BGP Gateway address";
  options.k8scontrole.gatewayVipIpv6HttpsTest = lib.mkEnableOption
    "the IPv6 HTTPS passthrough test proxy to the BGP Gateway address";
  options.k8scontrole.ingressGatewayMigrationDemo = lib.mkEnableOption
    "the separate IPv6 TCP entry for the Kubernetes migration demo proxy";
  options.k8scontrole.apiIpv6Proxy = lib.mkEnableOption
    "the staged IPv6 Kubernetes API proxy with a locally configured source address";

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
    '' + lib.optionalString config.k8scontrole.gatewayVipProtocolTest ''

      frontend gateway_vip_tcp_test
        bind ${host.ip4}:8080
        default_backend gateway_vip_tcp_test_backend

      backend gateway_vip_tcp_test_backend
        server shared_gateway_tcp 198.18.0.1:8080 check
    '' + lib.optionalString config.k8scontrole.gatewayVipIpv6HttpTest ''

      frontend gateway_vip_ipv6_http_test
        bind [${host.ip6}]:80 v6only
        default_backend gateway_vip
    '' + lib.optionalString config.k8scontrole.gatewayVipIpv6HttpsTest ''

      frontend gateway_vip_ipv6_https_test
        bind [${host.ip6}]:443 v6only
        default_backend gateway_vip_https

      backend gateway_vip_https
        server shared_gateway_https 198.18.0.1:443 check
    '' + lib.optionalString config.k8scontrole.ingressGatewayMigrationDemo ''

      frontend ingress_gateway_migration_demo
        bind [${host.ip6}]:18081 v6only
        default_backend ingress_gateway_migration_proxy

      backend ingress_gateway_migration_proxy
        balance roundrobin
        ${lib.concatStringsSep "\n  " (lib.mapAttrsToList
          (name: node: "server ${name} ${node.ip4}:31881 check")
          gatewayNodes)}
    '' + lib.optionalString config.k8scontrole.apiIpv6Proxy ''

      frontend kubernetes_api_ipv6
        bind [${host.ip6}]:${toString vars.apiEndpoint.port} v6only
        default_backend control_planes
    '';
  };

  systemd.services.gateway-vip-udp-test = lib.mkIf config.k8scontrole.gatewayVipProtocolTest {
    description = "Temporary Gateway UDP test proxy";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      DynamicUser = true;
      ExecStart = "${pkgs.socat}/bin/socat -T 5 UDP4-RECVFROM:15353,bind=${host.ip4},reuseaddr,fork UDP4:198.18.0.1:5353";
      Restart = "on-failure";
      NoNewPrivileges = true;
    };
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
    {
      assertion = !config.k8scontrole.gatewayVipProtocolTest
        || (config.k8scontrole.bgpGatewayRouting or false);
      message = "The Gateway protocol test proxies require BGP Gateway routing.";
    }
    {
      assertion = !config.k8scontrole.gatewayVipIpv6HttpTest
        || config.k8scontrole.gatewayVipHttpProxy;
      message = "The IPv6 Gateway HTTP test requires the Gateway VIP HTTP proxy.";
    }
    {
      assertion = !config.k8scontrole.gatewayVipIpv6HttpsTest
        || config.k8scontrole.gatewayVipIpv6HttpTest;
      message = "The IPv6 Gateway HTTPS test requires the IPv6 Gateway HTTP test proxy.";
    }
    {
      assertion = !config.k8scontrole.ingressGatewayMigrationDemo
        || config.k8scontrole.gatewayVipIpv6HttpsTest;
      message = "The migration demo must preserve the IPv6 Gateway HTTP and HTTPS proxies.";
    }
  ];

  networking.firewall.allowedTCPPorts =
    lib.optionals config.k8scontrole.gatewayVipHttpProxy [ 18080 ];
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -i ${iface} -s ${vars.apiLoadBalancer.allowedIPv4} -d ${host.ip4} -p tcp --dport ${toString vars.apiEndpoint.port} -j nixos-fw-accept
  '' + lib.optionalString config.k8scontrole.gatewayVipProtocolTest ''
    iptables -A nixos-fw -i ${iface} -d ${host.ip4} -p tcp --dport 8080 -j nixos-fw-accept
    iptables -A nixos-fw -i ${iface} -d ${host.ip4} -p udp --dport 15353 -j nixos-fw-accept
  '' + lib.optionalString config.k8scontrole.gatewayVipIpv6HttpTest ''
    ip6tables -A nixos-fw -i ${iface} -d ${host.ip6} -p tcp --dport 80 -j nixos-fw-accept
  '' + lib.optionalString config.k8scontrole.gatewayVipIpv6HttpsTest ''
    ip6tables -A nixos-fw -i ${iface} -d ${host.ip6} -p tcp --dport 443 -j nixos-fw-accept
  '' + lib.optionalString config.k8scontrole.ingressGatewayMigrationDemo ''
    ip6tables -A nixos-fw -i ${iface} -d ${host.ip6} -p tcp --dport 18081 -j nixos-fw-accept
  '' + lib.optionalString config.k8scontrole.apiIpv6Proxy ''
    ${pkgs.bash}/bin/bash ${./api-ipv6-firewall.sh} \
      ${lib.escapeShellArg iface} ${lib.escapeShellArg host.ip6} \
      ${toString vars.apiEndpoint.port} \
      /var/lib/k8scontrole/api-ipv6-source || \
      echo "Failed to add the source-restricted IPv6 API firewall rule" >&2
  '';
  };
}
