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
the peering configuration. After the test cleanup, no advertisement labeled
`bgp-test=isolated` remained.

The worker-2 agent initially failed to become Ready while waiting for BGP
CRDs. It recovered after the operator restart registered them. Node Ready
status alone did not verify pod networking during that interruption.

The baseline denies route imports and exports and starts bgpd with `-n`.
Do not treat `-n` as a sufficient safety barrier: a later test installed a
BGP route in the kernel despite the running process retaining that option.
After restoration, the running configuration did not show `bgp no-rib`.
In [FRR 10.7.1's source](https://github.com/FRRouting/frr/blob/frr-10.7.1/bgpd/bgp_vty.c),
that line is emitted when its runtime no-FIB flag is set; `-n` sets the
flag at startup, but the flag can also be changed at runtime. A reload
changing the flag is a possible explanation, not a confirmed cause.

On 2026-12-29, all ten sessions again showed zero received and sent prefixes;
the FRR VM reported IPv4 and IPv6 forwarding enabled. A single-address test
Service, IP pool and advertisement passed Kubernetes server-side dry run,
as did a proposed IPv4 peer selector. No resources were created by those dry
runs. The proposed `198.18.0.1/32` address is for an isolated test only; its
use elsewhere has not been ruled out.

An opt-in `bgp-lab-rib-stage-k8s-lb-1` target accepted only that prefix
and retained `-n`. An initial temporary activation with no advertisements
showed no BGP kernel routes; the baseline was restored. The operator then
created the test resources against the deny-all baseline. The Service was
assigned `198.18.0.1` without a NodePort, all five Cilium agents reported
advertising `198.18.0.1/32`, and the resources were removed.

In a subsequent coordinated test, FRR reported five BGP paths, marked
multipath, and `ip -4 route show proto bgp` showed the test prefix installed
with five kernel next hops despite bgpd running with `-n`. This contradicted
the expected RIB-only behavior. The test resources were removed, the baseline
was restored, and no IPv4 BGP kernel routes remained. Packet forwarding and
external reachability were not tested. The unsafe target and its lab import
option have been removed from the current repository configuration; do not
activate the previously built candidate or an older revision containing it.
Investigate the cause before permitting any routes or repeating the test.

The opt-in test resources remain in
[tests/bgp-route-test](../../../tests/bgp-route-test/). On 2026-12-29 Flux
reported applying revision `f1eeb18`, and the IPv4 peer showed a selector for
advertisements labeled `bgp-test=isolated`. Flux later applied revision
`3833104`, and the live IPv4 peer no longer showed that selector.
The test Service disables NodePort allocation and passed a separate
server-side dry run. The test resources are not part of Flux's infrastructure
Kustomization. Their earlier tests do not establish end-to-end forwarding.

## Intended change

The planned L2 network and OPNsense gateway could route a separate Service
pool to the existing FRR VM. An alternative is FRR on OPNsense, but its BGP,
ECMP, filtering and failure behavior have not been tested or selected.
Neither design is deployed. Keep the existing deny-all policy until the
unexpected kernel installation is understood, addresses and the full traffic
path are approved, and a controlled test is ready. Verify pod connectivity,
filtering, ECMP, external access, route
withdrawal and return traffic. Do not assume an IPv6 subnet is available for
service addresses.

The operator selected `198.18.0.1/32` for an internal Gateway Service
address. The repository prepares an IPv4 pool and advertisement restricted
to `platform-gateway/cilium-gateway-shared`, and the opt-in
`bgp-gateway-routing-k8s-lb-1` target permits only that prefix from the nodes
and requests five ECMP paths. Unlike the baseline, this target intentionally
allows kernel route installation and does not start bgpd with `-n`. IPv6
imports and all BGP exports remain denied; the API HAProxy configuration is
unchanged. This is a proposed configuration, not verified live behavior.
Build and validate it before activation, and use a rollback watchdog.

The address is from the benchmarking range, not a public Internet address.
An external-facing path to the FRR VM, forwarding or proxying for the
Gateway protocols, return traffic, and failover still require verification.
Avoid running the old isolated test pool at the same time: it overlaps this
single-address pool.

See [FRR stage](../../../modules/router/bgp-router-stage.nix) and
[target architecture](../../TARGET_ARCHITECTURE.md).
