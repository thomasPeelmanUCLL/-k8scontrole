{ config, lib, name, pkgs, vars, ... }:
let
  kube = config.services.kubernetes;
  host = vars.additionalControlPlanes.${name};
  secrets = kube.secretsPath;
  etcdCert = "${secrets}/etcd.pem";
  etcdKey = "${secrets}/etcd-key.pem";
  peerNames =
    [ vars.cfsslIssuerHost ]
    ++ builtins.filter (peer: peer <= name) (builtins.attrNames vars.additionalControlPlanes);
  firewallPeerNames =
    [ vars.cfsslIssuerHost ] ++ builtins.attrNames vars.additionalControlPlanes;
  peerHost = peer:
    if builtins.hasAttr peer vars.hosts
    then vars.hosts.${peer}
    else vars.additionalControlPlanes.${peer};
  initialCluster = map
    (peer: "${peer}=https://${(peerHost peer).ip4}:2380")
    peerNames;
in
{
  assertions = [
    {
      assertion = builtins.hasAttr name vars.additionalControlPlanes;
      message = "Only an additional control-plane node may activate as an etcd member.";
    }
    {
      assertion = config.networking.firewall.backend == "iptables";
      message = "etcd members require the iptables firewall backend.";
    }
  ];

  services.etcd = {
    enable = true;
    inherit name;
    initialCluster = lib.mkForce initialCluster;
    initialClusterState = lib.mkForce "existing";
    initialAdvertisePeerUrls = lib.mkForce [ "https://${host.ip4}:2380" ];
    listenPeerUrls = lib.mkForce [
      "https://127.0.0.1:2380"
      "https://${host.ip4}:2380"
    ];
    listenClientUrls = lib.mkForce [ "https://127.0.0.1:2379" ];
    advertiseClientUrls = lib.mkForce [ "https://127.0.0.1:2379" ];
    trustedCaFile = lib.mkForce kube.caFile;
    certFile = lib.mkForce etcdCert;
    keyFile = lib.mkForce etcdKey;
    peerTrustedCaFile = lib.mkForce kube.caFile;
    peerCertFile = lib.mkForce etcdCert;
    peerKeyFile = lib.mkForce etcdKey;
    clientCertAuth = lib.mkForce true;
    peerClientCertAuth = lib.mkForce true;
  };

  systemd.services.etcd = {
    enable = lib.mkOverride 40 true;
    wantedBy = lib.mkForce [ "multi-user.target" ];
    after = [ "network-online.target" "kube-certmgr-bootstrap.service" ];
    requires = [ "network-online.target" "kube-certmgr-bootstrap.service" ];
    preStart = ''
      set -eu
      for file in ${lib.escapeShellArg kube.caFile} \
        ${lib.escapeShellArg etcdCert} ${lib.escapeShellArg etcdKey}; do
        if [ ! -s "$file" ]; then
          echo "Required etcd TLS file is missing or empty: $file" >&2
          exit 1
        fi
      done
      ${pkgs.openssl}/bin/openssl verify -purpose sslserver \
        -verify_ip ${lib.escapeShellArg host.ip4} \
        -CAfile ${lib.escapeShellArg kube.caFile} \
        ${lib.escapeShellArg etcdCert}
      ${pkgs.openssl}/bin/openssl verify -purpose sslclient \
        -CAfile ${lib.escapeShellArg kube.caFile} \
        ${lib.escapeShellArg etcdCert}
      cert_key_hash="$(${pkgs.openssl}/bin/openssl x509 -in ${lib.escapeShellArg etcdCert} -pubkey -noout \
        | ${pkgs.openssl}/bin/openssl pkey -pubin -outform DER \
        | ${pkgs.coreutils}/bin/sha256sum)"
      private_key_hash="$(${pkgs.openssl}/bin/openssl pkey -in ${lib.escapeShellArg etcdKey} -pubout -outform DER \
        | ${pkgs.coreutils}/bin/sha256sum)"
      if [ "$cert_key_hash" != "$private_key_hash" ]; then
        echo "etcd TLS certificate and private key do not match." >&2
        exit 1
      fi
    '';
  };

  networking.firewall.extraCommands = lib.concatMapStringsSep "\n" (peer: ''
    iptables -A nixos-fw -i ${vars.iface} -s ${(peerHost peer).ip4} -d ${host.ip4} -p tcp --dport 2380 -j nixos-fw-accept
  '') (builtins.filter (peer: peer != name) firewallPeerNames);
}
