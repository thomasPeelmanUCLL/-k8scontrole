# BGP and service routing

## What this layer does

BGP exchanges information about reachable IP prefixes. The intended setup has
Cilium on each registered node advertise selected Kubernetes LoadBalancer
service addresses to FRR. FRR can then select multiple equal-cost next hops
(ECMP) and the host can forward application packets toward eligible nodes.
BGP messages themselves are not the application traffic.

## Current setup

FRR runs outside Kubernetes on `k8s-lb-1`, with router ASN `64512` and
configured node ASN `64513`. It listens on TCP `179`, with peer and host
firewall entries for all five registered nodes over IPv4 and IPv6. On
2026-12-16, all ten sessions were established with zero accepted or sent
prefixes. FRR's BGP tables and kernel BGP routes were empty. Flux applied the
Cilium BGP setting and, after restarting the
operator, the five BGP CRDs appeared. All five agents were restarted,
reported healthy, and logged that their BGP controllers started. Flux applied
the peering configuration; no Cilium advertisements are configured.

The worker-2 agent initially failed to become Ready while waiting for BGP
CRDs. It recovered after the operator restart registered them. Node Ready
status alone did not verify pod networking during that interruption.

The staged configuration denies route imports and exports and starts bgpd
with `-n`, preventing it from installing BGP routes into the kernel.
Established sessions do not prove application forwarding or route filtering
against actual advertisements.

## Intended change

The planned L2 network and OPNsense gateway could route a separate Service
pool to the existing FRR VM. An alternative is FRR on OPNsense, but its BGP,
ECMP, filtering and failure behavior have not been tested or selected.
Neither design is deployed. Keep the existing deny-all policy and `-n` until
the addresses and full traffic path are approved and a controlled test is
ready. Verify pod connectivity, filtering, ECMP, external access, route
withdrawal and return traffic. Do not assume an IPv6 subnet is available for
service addresses.

See [FRR stage](../../../modules/router/bgp-router-stage.nix) and
[target architecture](../../TARGET_ARCHITECTURE.md).
