{ self, nixpkgs, system, vars, flakeHosts, lb, mkHost, mkActiveHost, mkLoadBalancer }:

{
  kubernetes-ca-fingerprint =
    let
      pkgs = nixpkgs.legacyPackages.${system};
    in
    pkgs.runCommand "kubernetes-ca-fingerprint" { nativeBuildInputs = [ pkgs.openssl ]; } ''
      set -o pipefail
      fingerprint=$(openssl x509 -in ${../../pki/kubernetes-ca.pem} -outform DER | sha256sum | cut -d ' ' -f 1)
      test "$fingerprint" = c61b8419159e265517e5f66732c14999371719beb5a6b8f5caa0c485dc04e295
      touch "$out"
    '';
  planned-control-plane-pki =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          cfg = self.nixosConfigurations.${name}.config;
          kube = cfg.services.kubernetes;
          specs = cfg.services.certmgr.specs;
          disabled = [ "cfssl" "kube-addon-manager" ];
          validSpec = spec:
            spec.authority.remote == "https://${vars.cfsslIssuerHost}:${toString cfg.services.cfssl.port}"
            && spec.authority.root_ca == kube.caFile
            && spec.authority.auth_key_file == "${kube.secretsPath}/apitoken.secret";
        in
        lib.all (service: !cfg.systemd.services.${service}.enable) disabled
        && !cfg.services.cfssl.enable
        && !kube.easyCerts
        && kube.pki.enable
        && !kube.pki.pkiTrustOnBootstrap
        && lib.all validSpec (builtins.attrValues specs)
        && specs.kubeletClient.request.CN == "system:node:${name}"
        && lib.elem vars.additionalControlPlanes.${name}.ip4 specs.apiServer.request.hosts
        && lib.elem vars.additionalControlPlanes.${name}.ip6 specs.apiServer.request.hosts
        && lib.elem vars.apiEndpoint.host specs.apiServer.request.hosts
        && lib.elem vars.apiLoadBalancer.ip4 specs.apiServer.request.hosts
        && lib.elem vars.additionalControlPlanes.${name}.ip4 specs.etcd.request.hosts
        && kube.apiserver.etcd.servers == [ "https://etcd.local:2379" ]
        && cfg.services.etcd.listenClientUrls == [ "https://127.0.0.1:2379" ]
        && !(builtins.hasAttr "serviceAccount" specs)
        && kube.apiserver.serviceAccountKeyFile == kube.pki.certs.serviceAccount.key
        && kube.apiserver.serviceAccountSigningKeyFile == kube.pki.certs.serviceAccount.key
        && builtins.elem "kube-certmgr-bootstrap.service" cfg.systemd.services.certmgr.requires
        && cfg.systemd.services.kube-certmgr-bootstrap.serviceConfig.Type == "oneshot"
        && cfg.systemd.services.kube-certmgr-bootstrap.serviceConfig.RemainAfterExit
        && lib.hasInfix (builtins.unsafeDiscardStringContext "${../../pki/kubernetes-ca.pem}") cfg.systemd.services.kube-certmgr-bootstrap.script
        && lib.hasInfix (builtins.unsafeDiscardStringContext "${../../pki/service-account-public.pem}") cfg.systemd.services.kube-certmgr-bootstrap.script
        && lib.hasInfix "Missing CFSSL token" cfg.systemd.services.kube-certmgr-bootstrap.script
        && lib.hasInfix "Missing service-account signing key" cfg.systemd.services.kube-certmgr-bootstrap.script;
    in
    assert lib.all validNode (builtins.attrNames vars.additionalControlPlanes);
    nixpkgs.legacyPackages.${system}.runCommand "planned-control-plane-pki" { } "touch $out";
  pki-renewal =
    let
      pkgs = nixpkgs.legacyPackages.${system};
      spec = pkgs.writeText "pki-test-spec.json"
        (builtins.toJSON self.nixosConfigurations.k8s-control-2.config.services.certmgr.specs.kubeletClient);
      bootstrap = pkgs.writeShellScript "pki-bootstrap-test"
        self.nixosConfigurations.k8s-control-2.config.systemd.services.kube-certmgr-bootstrap.script;
    in
    pkgs.testers.runNixOSTest {
      name = "pki-renewal";
      nodes.machine = { pkgs, ... }: {
        environment.systemPackages = with pkgs; [ openssl cfssl certmgr jq curl python3 ];
      };
      testScript = ''
        machine.start()
        machine.succeed("env spec=${spec} TMPDIR=/tmp bash ${../pki-renewal.sh}")
        machine.succeed("! ${bootstrap} > /tmp/bootstrap.log 2>&1 && grep -F 'Missing CFSSL token.' /tmp/bootstrap.log")
        machine.succeed("mkdir -p /var/lib/kubernetes/secrets; printf 0123456789abcdef0123456789abcdef > /var/lib/kubernetes/secrets/apitoken.secret; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out /var/lib/kubernetes/secrets/service-account-key.pem >/dev/null 2>&1")
        machine.succeed("! ${bootstrap} > /tmp/bootstrap.log 2>&1 && grep -F 'Service-account signing key does not match' /tmp/bootstrap.log")
        machine.succeed("mv /var/lib/kubernetes/secrets/apitoken.secret /tmp/token; ln -s /tmp/token /var/lib/kubernetes/secrets/apitoken.secret")
        machine.succeed("! ${bootstrap} > /tmp/bootstrap.log 2>&1 && grep -F 'PKI secrets must be regular files.' /tmp/bootstrap.log")
        machine.succeed("test ! -e /var/lib/kubernetes/secrets/ca.pem")
      '';
    };
  easy-certs-specs =
    let
      lib = nixpkgs.lib;
      validNode = name:
        let
          cfg = self.nixosConfigurations.${name}.config;
          managedCerts = if cfg.services.kubernetes.apiserver.enable then
            builtins.removeAttrs cfg.services.kubernetes.pki.certs [ "serviceAccount" ]
          else cfg.services.kubernetes.pki.certs;
          validCert = certName:
            let
              cert = cfg.services.kubernetes.pki.certs.${certName};
              request = cfg.services.certmgr.specs.${certName}.request;
            in
            request.CN == cert.CN
            && request.hosts == lib.optional (!lib.hasPrefix "system:" cert.CN) cert.CN ++ cert.hosts;
        in
        lib.all validCert (builtins.attrNames managedCerts)
        && (!cfg.services.kubernetes.apiserver.enable || (
          !(builtins.hasAttr "serviceAccount" cfg.services.certmgr.specs)
          && cfg.services.kubernetes.apiserver.serviceAccountKeyFile
            == cfg.services.kubernetes.pki.certs.serviceAccount.key
          && cfg.services.kubernetes.apiserver.serviceAccountSigningKeyFile
            == cfg.services.kubernetes.pki.certs.serviceAccount.key
        ));
    in
    assert lib.all validNode (builtins.attrNames flakeHosts);
    nixpkgs.legacyPackages.${system}.runCommand "easy-certs-specs" { } "touch $out";
}
