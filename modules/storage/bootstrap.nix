{ lib, pkgs, vars, ... }:

{
  networking.hostName = "k8s-storage-1";
  networking.enableIPv6 = false;
  networking.useNetworkd = true;
  networking.useDHCP = false;
  systemd.network.networks."10-ens3" = {
    matchConfig.Name = "ens3";
    networkConfig.DHCP = "ipv4";
    linkConfig.RequiredFamilyForOnline = "ipv4";
  };

  boot.loader.grub = {
    enable = true;
    device = "/dev/sda";
  };

  fileSystems."/srv/k8s-shared" = {
    device = "/dev/disk/by-uuid/ec7a36e8-8399-4b33-8366-d24a7da2b41f";
    fsType = "ext4";
    options = [ "nofail" ];
  };

  users.users.tom = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      (import ../system/tom-ssh-key.nix)
      (import ./control1-ssh-key.nix)
    ];
  };
  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };
  networking.firewall = {
    enable = true;
    backend = "iptables";
    extraCommands = lib.concatMapStringsSep "\n" (source: ''
      iptables -A nixos-fw -i ens3 -s ${source} -p tcp --dport 22 -j nixos-fw-accept
    '') [ vars.hosts.k8s-control-1.ip4 vars.apiLoadBalancer.ip4 ];
  };

  environment.systemPackages = with pkgs; [ git curl nano ];
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  system.stateVersion = "26.11";
}
