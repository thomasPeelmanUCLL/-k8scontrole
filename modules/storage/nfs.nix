{ lib, vars, ... }:

let
  workers = [ vars.hosts.k8s-worker-1.ip4 vars.hosts.k8s-worker-2.ip4 ];
  mountUnit = "srv-k8s\\x2dshared.mount";
in
{
  services.nfs.server = {
    enable = true;
    hostName = "10.1.1.123";
    exports."/srv/k8s-shared" = lib.genAttrs workers (_: [
      "rw"
      "sync"
      "root_squash"
      "no_subtree_check"
      "fsid=0"
      "mountpoint"
    ]);
  };

  services.nfs.settings.nfsd = {
    vers3 = "n";
    vers4 = "y";
  };

  systemd.services.nfs-server = {
    bindsTo = [ mountUnit ];
    after = [ mountUnit ];
    unitConfig.RequiresMountsFor = "/srv/k8s-shared";
  };
  systemd.services.nfsdcld.partOf = [ "nfs-server.service" ];

  networking.firewall.extraCommands = lib.mkAfter (lib.concatMapStringsSep "\n" (source: ''
    iptables -A nixos-fw -i ens3 -s ${source} -p tcp --dport 2049 -j nixos-fw-accept
  '') workers);
}
