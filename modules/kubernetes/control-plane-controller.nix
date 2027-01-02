{ config, host, lib, vars, ... }:
let
  localApi = "https://${host.ip4}:${toString vars.apiEndpoint.port}";
in
{
  assertions = [
    {
      assertion = config.systemd.services.kube-apiserver.enable;
      message = "Control-plane controllers require the local API server.";
    }
    {
      assertion = config.services.kubernetes.controllerManager.leaderElect
        && config.services.kubernetes.scheduler.leaderElect;
      message = "Control-plane controllers require leader election.";
    }
  ];

  services.kubernetes = {
    controllerManager.kubeconfig.server = localApi;
    scheduler.kubeconfig.server = localApi;
  };

  systemd.services = lib.genAttrs [ "kube-controller-manager" "kube-scheduler" ] (_: {
    enable = lib.mkOverride 40 true;
    requires = [ "kube-certmgr-bootstrap.service" ];
    wants = [ "kube-apiserver.service" ];
    after = [ "kube-apiserver.service" "kube-certmgr-bootstrap.service" ];
  });
}
