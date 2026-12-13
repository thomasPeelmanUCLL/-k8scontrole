{ config, host, lib, name, vars, ... }:
let
  isIssuer = name == vars.apiEndpoint.host;
  rootCa = ../pki/root-ca.pem;
  issuerCa = ../pki/intermediate-ca.pem;
  cfsslDir = config.services.cfssl.dataDir;
  caPrefix = "${cfsslDir}/issuer-ca";
  kubeSecretsDir = config.services.kubernetes.secretsPath;
  kubeCaFile = "${kubeSecretsDir}/ca.pem";
  apiTokenFile = "${kubeSecretsDir}/apitoken.secret";
  remote = "https://${vars.apiEndpoint.host}:${toString config.services.cfssl.port}";
  certs = config.services.kubernetes.pki.certs;

  mkCertmgrSpec = _: cert: {
    inherit (cert) action;
    authority = {
      inherit remote;
      root_ca = rootCa;
      profile = "default";
      auth_key_file = apiTokenFile;
    };
    certificate.path = cert.cert;
    private_key = cert.privateKeyOptions;
    request = {
      inherit (cert) CN;
      hosts = lib.unique (
        cert.hosts
        ++ lib.optional (cert.name == "kube-apiserver") cert.CN
        ++ lib.optionals (cert.name == "kubelet") [
          cert.CN
          host.ip4
          host.ip6
        ]
      );
      key = {
        algo = "rsa";
        size = 2048;
      };
      names = [ cert.fields ];
    };
  };
in
{
  sops.useSystemdActivation = true;

  sops.secrets.issuer-ca-key = lib.mkIf isIssuer {
    sopsFile = ../secrets/nixos/k8s-control-1.yaml;
    key = "issuer-ca-key";
    path = "${caPrefix}-key.pem";
    owner = "cfssl";
    group = "cfssl";
    mode = "0400";
  };

  services.kubernetes = {
    easyCerts = lib.mkForce false;
    caFile = rootCa;

    pki = {
      enable = true;
      genCfsslCACert = false;
      pkiTrustOnBootstrap = false;
      caCertPathPrefix = caPrefix;
      cfsslAPIExtraSANs = lib.unique [ host.ip4 host.ip6 ];
    };

    apiserver.clientCaFile = rootCa;
    apiserver.etcd.caFile = rootCa;
    controllerManager.rootCaFile = lib.mkForce rootCa;
    kubelet.clientCaFile = rootCa;
  };

  services.etcd.trustedCaFile = rootCa;

  services.cfssl = lib.mkIf isIssuer {
    ca = "${caPrefix}.pem";
    caKey = "file:${caPrefix}-key.pem";
    caBundle = rootCa;
    intBundle = issuerCa;
  };

  services.certmgr.specs = lib.mkForce (lib.mapAttrs mkCertmgrSpec certs);

  systemd.services.cfssl = lib.mkIf isIssuer {
    after = [ "sops-install-secrets.service" ];
    requires = [ "sops-install-secrets.service" ];
  };

  systemd.tmpfiles.rules = [
    "d ${kubeSecretsDir} 0750 kubernetes kubernetes -"
    "L+ ${kubeCaFile} - kubernetes kubernetes - ${toString rootCa}"
  ] ++ lib.optionals isIssuer [
    "d ${cfsslDir} 0700 cfssl cfssl -"
    "L+ ${caPrefix}.pem - cfssl cfssl - ${toString issuerCa}"
  ];

  assertions = [
    {
      assertion = !config.services.kubernetes.easyCerts;
      message = "The staged PKI configuration must not use easyCerts.";
    }
    {
      assertion = config.services.kubernetes.pki.enable;
      message = "The staged PKI configuration requires the Kubernetes PKI module.";
    }
  ];
}
