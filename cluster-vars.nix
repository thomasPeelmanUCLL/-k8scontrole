let
  hosts = {
    k8s-control-1 = {
      role = "control-plane";
      ip4 = "10.1.1.237";
      ip6 = "2001:6a8:2880:1483:1:ff:fed6:23"; # TODO verify: ip -6 addr show ens3
    };
    k8s-worker-1 = {
      role = "worker";
      ip4 = "10.1.1.71";
      ip6 = "2001:6a8:2880:1483:1:ff:fed6:24"; # TODO verify: ip -6 addr show ens3
    };
  };
in {
  # Primary remote. Switching to GitHub = change this URL + Flux deploy key.
  gitUrl = "ssh://git@git.iswleuven.be/CHANGE-ME/nixos-k8s-fleet.git";

  iface = "ens3"; # TODO confirm on the worker
  pods4 = "10.244.0.0/16";
  pods6 = "fd73:7ab4:1c90:100::/56";
  svc4 = "10.96.0.0/16";
  svc6 = "fd73:7ab4:1c90:200::/112";
  svcApi6 = "fd73:7ab4:1c90:200::1";
  dns4 = "10.96.0.10";
  k8sVersion = "1.36.3";

  inherit hosts;
  control = hosts.k8s-control-1 // { name = "k8s-control-1"; };
}
