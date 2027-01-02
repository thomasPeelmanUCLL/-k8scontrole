{ config, lib, name, vars, ... }:
{
  assertions = [
    {
      assertion = builtins.hasAttr name vars.additionalControlPlanes;
      message = "The staged API server is only for an additional control-plane node.";
    }
    {
      assertion = config.services.etcd.enable && !config.services.cfssl.enable;
      message = "The staged API server requires local etcd and the remote CFSSL issuer.";
    }
  ];

  services.kubernetes.apiserver.extraOpts = "--endpoint-reconciler-type=lease";

  systemd.services.kube-apiserver = {
    enable = lib.mkOverride 40 true;
    requires = [ "kube-certmgr-bootstrap.service" ];
    wants = [ "network-online.target" "etcd.service" ];
    after = [ "network-online.target" "etcd.service" "kube-certmgr-bootstrap.service" ];
  };
}
