{ lib, vars, host, ... }:
{
  # TODO: restrict by source address once the node subnet is final.
  networking.firewall.interfaces.${vars.iface} = {
    allowedTCPPorts = [ 10250 ]
      ++ lib.optionals (host.role == "control-plane") [ 6443 8888 ]; # 8888 = cfssl (node join)
    allowedUDPPorts = [ 8472 ]; # Flannel VXLAN
  };
}
