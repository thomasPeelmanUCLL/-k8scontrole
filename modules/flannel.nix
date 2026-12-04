{ lib, vars, host, ... }:
{
  services.kubernetes.flannel = {
    enable = true;
    openFirewallPorts = false;
  };

  services.flannel = {
    iface = vars.iface;
    publicIp = host.ip4;
    # The module expects an IPv4-only Network field.
    network = lib.mkForce vars.pods4;
    extraNetworkConfig = {
      EnableIPv4 = true;
      EnableIPv6 = true;
      IPv6Network = vars.pods6;
      IPv6SubnetLen = 64;
    };
  };
  systemd.services.flannel.environment.FLANNELD_IP_MASQ = "true";

  # Pods must reach host services (API server via ClusterIP, DNS, kubelet).
  # Without this, nixos-fw only accepts 6443 on the LAN interface.
  networking.firewall.trustedInterfaces = [ "mynet" "flannel.1" "flannel-v6.1" ];
}
