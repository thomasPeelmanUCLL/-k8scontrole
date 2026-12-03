{ lib, pkgs, vars, name, host, ... }:
{
  networking.hostName = name;
  networking.extraHosts = lib.concatStringsSep "\n"
    (lib.mapAttrsToList (n: h: "${h.ip4} ${n}") vars.hosts);

  # Servers should not rotate source addresses (kubelet nodeIp).
  networking.tempAddresses = "disabled";

  # Static IPv6 matching the address CloudStack shows for the instance.
  # IPv4 stays on DHCP; the default IPv6 route still comes from router advertisements.
  networking.interfaces.${vars.iface}.ipv6.addresses = [
    { address = host.ip6; prefixLength = vars.ip6PrefixLength; }
  ];

  users.users.tom = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKwIqtxiBKnQ5Vz8UVnA9go4eF2++FzX3Upnm/p+EitH eddsa-key-20261031"
    ];
  };
  # Key-only login, so sudo has no password to ask for.
  security.sudo.wheelNeedsPassword = false;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  services.openssh.enable = true;

  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
    "net.ipv6.conf.default.accept_ra" = 2;
    "net.ipv6.conf.${vars.iface}.accept_ra" = 2;
  };

  system.stateVersion = "26.05";
}
