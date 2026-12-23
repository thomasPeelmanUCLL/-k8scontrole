{ config, lib, pkgs, ... }:
let
  kube = config.services.kubernetes;
  token = "${kube.secretsPath}/apitoken.secret";
  signer = kube.pki.certs.serviceAccount.key;
  ca = ../../pki/kubernetes-ca.pem;
in
{
  services.cfssl.enable = lib.mkForce false;
  services.kubernetes.pki.pkiTrustOnBootstrap = lib.mkForce false;

  systemd.services = (lib.genAttrs [
    "cfssl"
    "etcd"
    "kube-apiserver"
    "kube-controller-manager"
    "kube-scheduler"
    "kube-addon-manager"
    "kubelet"
    "kube-proxy"
  ] (_: { enable = lib.mkForce false; })) // {
    kube-certmgr-bootstrap = {
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = lib.mkForce ''
        set -euo pipefail
        test -f ${lib.escapeShellArg token} && test -s ${lib.escapeShellArg token} || { echo "Missing CFSSL token." >&2; exit 1; }
        test -f ${lib.escapeShellArg signer} && test -s ${lib.escapeShellArg signer} || { echo "Missing service-account signing key." >&2; exit 1; }
        test ! -L ${lib.escapeShellArg token} && test ! -L ${lib.escapeShellArg signer} || {
          echo "PKI secrets must be regular files." >&2
          exit 1
        }
        token_value="$(${pkgs.coreutils}/bin/cat ${lib.escapeShellArg token})"
        [[ "$token_value" =~ ^[[:xdigit:]]{32}$ ]] || { echo "Invalid CFSSL token." >&2; exit 1; }
        unset token_value
        actual="$(${pkgs.openssl}/bin/openssl pkey -in ${lib.escapeShellArg signer} -pubout -outform DER | ${pkgs.coreutils}/bin/sha256sum)"
        expected="$(${pkgs.openssl}/bin/openssl pkey -pubin -in ${../../pki/service-account-public.pem} -outform DER | ${pkgs.coreutils}/bin/sha256sum)"
        test "$actual" = "$expected" || { echo "Service-account signing key does not match the pinned public key." >&2; exit 1; }
        ${pkgs.coreutils}/bin/chown root:root ${lib.escapeShellArg token}
        ${pkgs.coreutils}/bin/chmod 0400 ${lib.escapeShellArg token}
        ${pkgs.coreutils}/bin/chown kubernetes:kubernetes ${lib.escapeShellArg signer}
        ${pkgs.coreutils}/bin/chmod 0400 ${lib.escapeShellArg signer}
        ${pkgs.coreutils}/bin/install -m 0644 ${ca} ${lib.escapeShellArg kube.caFile}
      '';
    };
    certmgr = {
      requires = [ "kube-certmgr-bootstrap.service" ];
      after = [ "kube-certmgr-bootstrap.service" ];
    };
  };
}
