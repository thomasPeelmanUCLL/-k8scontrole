{ config, lib, ... }:
let
  certs = config.services.kubernetes.pki.certs;
  clientIdentityCerts = lib.filterAttrs (_: cert: lib.hasPrefix "system:" cert.CN) certs;
in
{
  # Kubernetes identity CNs are not DNS names and CFSSL omits them from SANs.
  services.certmgr.specs = lib.mkIf config.services.kubernetes.easyCerts (
    lib.mapAttrs (_: cert: {
      request = lib.mkForce {
        inherit (cert) CN;
        hosts = cert.hosts;
        key = {
          algo = "rsa";
          size = 2048;
        };
        names = [ cert.fields ];
      };
    }) clientIdentityCerts
  );
}
