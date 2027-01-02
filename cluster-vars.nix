let
  hosts = {
    k8s-control-1 = {
      role = "control-plane";
      ip4 = "10.1.1.237";
      # CloudStack-assigned IPv6 (EUI-64 from MAC 02:01:00:d6:00:23), set statically in modules/system/base.nix
      ip6 = "2001:6a8:2880:1483:1:ff:fed6:23";
      disableKubeProxy = true;
    };
    k8s-worker-1 = {
      role = "worker";
      ip4 = "10.1.1.71";
      # CloudStack-assigned IPv6 (EUI-64 from MAC 02:01:00:d6:00:24)
      ip6 = "2001:6a8:2880:1483:1:ff:fed6:24";
      disableKubeProxy = true;
    };
    k8s-worker-2 = {
      role = "worker";
      ip4 = "10.1.1.154";
      ip6 = "2001:6a8:2880:1483:1:ff:fed6:28";
      disableKubeProxy = true;
    };
  };
  apiLoadBalancer = {
    name = "k8s-lb-1";
    ip4 = "10.1.1.248";
    ip6 = "2001:6a8:2880:1483:1:ff:fed6:2c";
    allowedIPv4 = "10.1.1.0/24";
  };
in {
  # Primary remote. SSH (port 22) is blocked from some networks, so HTTPS is the safe default.
  gitUrl = "https://git.iswleuven.be/Pants/k8scontrole.git";

  iface = "ens3"; # default interface confirmed on existing nodes
  ip6PrefixLength = 64;
  pods4 = "10.244.0.0/16";
  pods6 = "fd73:7ab4:1c90:100::/56";
  ciliumPods4 = "10.245.0.0/16";
  ciliumPods6 = "fd73:7ab4:1c90:300::/56";
  svc4 = "10.96.0.0/16";
  svc6 = "fd73:7ab4:1c90:200::/112";
  svcApi6 = "fd73:7ab4:1c90:200::1";
  dns4 = "10.96.0.10";
  k8sVersion = "1.37.2";

  inherit hosts;
  inherit apiLoadBalancer;
  bgp = {
    routerAsn = 64512;
    nodeAsn = 64513;
  };
  cfsslIssuerHost = "k8s-control-1";
  # Additional active control planes; kept separate for their shared-CA configuration.
  additionalControlPlanes = {
    k8s-control-2 = {
      ip4 = "10.1.1.178";
      ip6 = "2001:6a8:2880:1483:1:ff:fed6:29";
      disableKubeProxy = true;
    };
    k8s-control-3 = {
      ip4 = "10.1.1.141";
      ip6 = "2001:6a8:2880:1483:1:ff:fed6:2a";
      disableKubeProxy = true;
    };
  };
  # masterAddress also identifies the control-plane/etcd host; keep it on
  # control-1. API clients use the load balancer's address below.
  apiEndpoint = {
    host = "k8s-control-1";
    address = apiLoadBalancer.ip4;
    port = 6443;
  };
}
