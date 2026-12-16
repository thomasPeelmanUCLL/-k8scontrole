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
2026-12-16, all ten peers were `Idle` or `Connect`, with no established
sessions. The last live check found no Cilium BGP API resources or enabled
setting. Enabling the Cilium BGP control plane is now configured in Git but
has not yet been deployed or verified.

The staged configuration denies route imports and exports and starts bgpd
with `-n`, preventing it from installing BGP routes into the kernel. TCP
reachability from control-1 was checked over IPv4 and IPv6; that is not a
peering or forwarding test.

## Intended change

After Flux applies the Cilium setting, restart the agents in a controlled
rollout and verify their health and BGP API resources. Then configure peering
without advertisements and verify the sessions. Choose approved service pools
and verify CloudStack forwarding before allowing specific routes and kernel
installation. Verify
ECMP, external client access, route withdrawal and return traffic. Do not
assume the router VM's own IPv6 subnet is available for service addresses.

See [FRR stage](../../../modules/bgp-router-stage.nix) and
[target architecture](../../TARGET_ARCHITECTURE.md).
