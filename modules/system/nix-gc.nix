{ config, lib, name, pkgs, ... }:
let
  schedules = {
    k8s-control-1 = "00:00";
    k8s-control-2 = "01:00";
    k8s-control-3 = "02:00";
    k8s-worker-1 = "03:00";
    k8s-worker-2 = "04:00";
    k8s-lb-1 = "05:00";
  };
in
lib.mkIf (builtins.hasAttr name schedules) {
  nix.gc = {
    automatic = true;
    dates = schedules.${name};
    persistent = false;
    randomizedDelaySec = "10min";
  };

  systemd.services.nix-gc = {
    path = [ config.nix.package pkgs.coreutils ];
    preStart = ''
      ${pkgs.bash}/bin/bash ${./nix-gc-prune.sh} \
        /nix/var/nix/profiles/system /run/booted-system \
        /var/lib/nix-gc/boot-refresh-pending
    '';
    serviceConfig = {
      IOSchedulingClass = "idle";
      Nice = 19;
      StateDirectory = "nix-gc";
    };
  };
}
