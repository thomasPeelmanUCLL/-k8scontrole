{ lib, pkgs, vars, name, host, ... }:
let
  iface = host.iface or vars.iface;
in
{
  imports = [ ./nix-gc.nix ];

  networking.hostName = name;
  networking.extraHosts = lib.concatStringsSep "\n"
    (lib.mapAttrsToList (n: h: "${h.ip4} ${n}")
      (vars.hosts // vars.plannedControlPlanes));

  # Servers should not rotate source addresses (kubelet nodeIp).
  networking.tempAddresses = "disabled";

  boot.loader.grub = {
    enable = true;
    device = "/dev/sda";
  };

  # NetworkManager is replaced by systemd-networkd: IPv4 via DHCP, static IPv6
  # matching CloudStack, default IPv6 route from router advertisements.
  networking.useNetworkd = true;
  networking.useDHCP = false;
  networking.networkmanager.enable = false;
  systemd.network.networks."10-${iface}" = {
    matchConfig.Name = iface;
    address = [ "${host.ip6}/${toString vars.ip6PrefixLength}" ];
    networkConfig = {
      DHCP = "ipv4";
      IPv6AcceptRA = true;
    };
  };

  users.users.tom = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKwIqtxiBKnQ5Vz8UVnA9go4eF2++FzX3Upnm/p+EitH eddsa-key-20261031"
    ];
  };
  # Key-only login, so sudo has no password to ask for.
  security.sudo.wheelNeedsPassword = false;

  environment.systemPackages = with pkgs; [ git curl wget nano ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  # mkDefault: the Kubernetes kubelet module also sets ip_forward.
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = lib.mkDefault 1;
    "net.ipv6.conf.all.forwarding" = lib.mkDefault 1;
    "net.ipv6.conf.default.accept_ra" = 2;
    "net.ipv6.conf.${iface}.accept_ra" = 2;
  };

  system.stateVersion = "26.05";
}
