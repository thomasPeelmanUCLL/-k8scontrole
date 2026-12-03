{ lib, pkgs, vars, name, ... }:
{
  # TODO: copy users + authorized keys from the existing control repo's base.nix
  networking.hostName = name;
  networking.extraHosts = lib.concatStringsSep "\n"
    (lib.mapAttrsToList (n: h: "${h.ip4} ${n}") vars.hosts);

  # Servers should not rotate source addresses (Flannel / kubelet nodeIp).
  networking.tempAddresses = "disabled";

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
