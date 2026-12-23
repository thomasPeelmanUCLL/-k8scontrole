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
- On 2026-12-16, the operator reported that CloudStack shows an isolated
  dual-stack network with IPv6 routing marked `Static`. Its details list the
  guest IPv6 `/64` as an upstream route via
  `2001:6a8:2880:1480:1c01:64ff:fe00:a3`. This is a reported CloudStack
  configuration, not a verified route for Kubernetes Service addresses.

## Still to verify

A Kubernetes service IP is not automatically a VM IP. CloudStack must permit
the chosen service-address ranges and deliver their traffic to FRR; IPv6
routing, anti-spoofing and return paths still need verification. The reported
guest `/64` being routed to the CloudStack network does not establish that
individual Service addresses can be forwarded through the FRR VM.

The operator plans a separate L2 network with OPNsense and one public IPv4.
The WAN attachment, LAN subnet, VM interfaces and any IPv6 prefix are not yet
known. Confirm forwarding and anti-spoofing policies before use. Do not change
the current VM addresses or default routes until a staged migration and
rollback are prepared; see the
[migration checklist](../../../PRODUCTION_READINESS.md#opnsense-network-migration).

See [host networking](../../../modules/system/base.nix),
[host firewall](../../../modules/network/firewall.nix) and
[router firewall](../../../modules/router/bgp-router-stage.nix).
