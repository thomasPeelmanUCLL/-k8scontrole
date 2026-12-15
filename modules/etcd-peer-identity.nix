{ config, lib, name, vars, host, ... }:
{
  assertions = [{
    assertion = name == vars.cfsslIssuerHost && config.services.etcd.enable;
    message = "etcd peer identity is only for the existing etcd member.";
  }];

  services.etcd.initialAdvertisePeerUrls =
    lib.mkForce [ "https://${host.ip4}:2380" ];
}
