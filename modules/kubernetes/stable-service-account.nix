{ config, lib, name, vars, ... }:
let
  kube = config.services.kubernetes;
  isAdditionalControlPlane = builtins.hasAttr name vars.additionalControlPlanes;
  token = "${kube.secretsPath}/apitoken.secret";
  remote = "https://${vars.cfsslIssuerHost}:${toString config.services.cfssl.port}";
  managedCerts = builtins.removeAttrs kube.pki.certs [ "serviceAccount" ];
  apiCerts = [ "apiServer" "apiserverProxyClient" "apiserverKubeletClient" "apiserverEtcdClient" ];
  mkSpec = certName: cert: {
    action =
      if !isAdditionalControlPlane then cert.action
      else if certName == "etcd" && config.systemd.services.etcd.enable then cert.action
      else if builtins.elem certName apiCerts && config.systemd.services.kube-apiserver.enable then cert.action
      else if builtins.elem certName [ "controllerManager" "controllerManagerClient" ]
        && config.systemd.services.kube-controller-manager.enable then cert.action
      else if certName == "schedulerClient" && config.systemd.services.kube-scheduler.enable then cert.action
      else if builtins.elem certName [ "kubelet" "kubeletClient" ]
        && config.systemd.services.kubelet.enable then cert.action
      else if certName == "kubeProxyClient" && config.systemd.services.kube-proxy.enable then cert.action
      else "";
    authority = {
      inherit remote;
      root_ca = cert.caCert;
      profile = "default";
      auth_key_file = token;
    };
    certificate.path = cert.cert;
    private_key = cert.privateKeyOptions;
    request = {
      inherit (cert) CN;
      hosts = lib.optional (!lib.hasPrefix "system:" cert.CN) cert.CN ++ cert.hosts;
      key = { algo = "rsa"; size = 2048; };
      names = [ cert.fields ];
    };
  };
in
{
  config = lib.mkIf kube.pki.enable {
    services.certmgr.specs = lib.mkForce (lib.mapAttrs mkSpec managedCerts);
    services.kubernetes.apiserver.serviceAccountKeyFile =
      lib.mkForce kube.pki.certs.serviceAccount.key;
  };
}
