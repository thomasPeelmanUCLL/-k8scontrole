# BGP and service routing

## What this layer does

BGP exchanges information about reachable IP prefixes. The intended setup has
Cilium on each registered node advertise selected Kubernetes LoadBalancer
service addresses to FRR. FRR can then select multiple equal-cost next hops
(ECMP) and the host can forward application packets toward eligible nodes.
BGP messages themselves are not the application traffic.

## Current setup

FRR runs outside Kubernetes on `k8s-lb-1`, with router ASN `64512` and
configured node ASN `64513`. It listens on TCP `179`, with host firewall
rules for the three nodes registered when the FRR stage was deployed.
Control-2 and control-3 have since joined. The repository now includes their
IPv4 and IPv6 peer and firewall entries, but this change has not been deployed.
No BGP sessions were established at the last check; Cilium BGP is not configured.

The staged configuration denies route imports and exports and starts bgpd
with `-n`, preventing it from installing BGP routes into the kernel. TCP
reachability from control-1 was checked over IPv4 and IPv6; that is not a
peering or forwarding test.

## Intended change

Establish sessions, choose approved service pools, and verify CloudStack
forwarding before allowing specific routes and kernel installation. Verify
ECMP, external client access, route withdrawal and return traffic. Do not
assume the router VM's own IPv6 subnet is available for service addresses.

See [FRR stage](../../../modules/bgp-router-stage.nix) and
[target architecture](../../TARGET_ARCHITECTURE.md).
