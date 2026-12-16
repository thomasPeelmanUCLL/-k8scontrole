# CloudStack and instance networking

## What this layer does

CloudStack gives each VM a network interface and connectivity on the guest
network. The VM's NixOS firewall controls traffic reaching its host processes.
This layer carries traffic between instances; it is separate from Kubernetes
pod and Service addressing.

## Current setup

- The isolated dual-stack guest network uses IPv4 `10.1.1.0/24` and IPv6
  `2001:6a8:2880:1483::/64`.
- The hosts use `ens3`; IPv4 is obtained through DHCP and the configured IPv6
  address matches the CloudStack-assigned address.
- The FRR/HAProxy VM uses `10.1.1.248`. CloudStack's IPv4 guest gateway was
  observed at `10.1.1.1`; its IPv6 default route uses a link-local gateway.
- Host firewall rules restrict Kubernetes, Cilium and BGP ports to the
  configured sources. CloudStack firewall and forwarding rules are separate.

## Still to verify

A Kubernetes service IP is not automatically a VM IP. CloudStack must permit
the chosen service-address ranges and deliver their traffic to FRR; IPv6
routing, anti-spoofing and return paths still need verification.

See [host networking](../../../modules/base.nix),
[host firewall](../../../modules/firewall.nix) and
[router firewall](../../../modules/bgp-router-stage.nix).
