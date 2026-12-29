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

On 2026-12-29, all ten sessions again showed zero received and sent prefixes;
the FRR VM reported IPv4 and IPv6 forwarding enabled. A single-address test
Service, IP pool and advertisement passed Kubernetes server-side dry run,
as did a proposed IPv4 peer selector. No resources were created by those dry
runs. The proposed `198.18.0.1/32` address is for an isolated test only; its
use elsewhere has not been ruled out.

An opt-in `bgp-lab-rib-stage-k8s-lb-1` target is prepared to accept only
that IPv4 prefix into FRR while retaining `-n`, denying all exports and IPv6
imports, and preserving the API HAProxy and firewall settings. It is not
persistently deployed. On 2026-12-29, its Nix build and FRR syntax check
passed. During a temporary activation all ten BGP sessions were established,
the test prefix list was present, bgpd retained `-n`, and no BGP routes
appeared in either kernel routing table. Sampled API and website checks
passed; the operator restored the baseline and stopped the rollback watchdog.
No test advertisement was active, so route import was not verified. The
opt-in resources are in
[tests/bgp-route-test](../../../tests/bgp-route-test/). The repository
configures the Flux-managed IPv4 peer to select only advertisements labeled
`bgp-test=isolated`; live reconciliation of that selector is not yet verified.
The test Service disables NodePort allocation and passed a separate
server-side dry run. The test resources are not part of Flux's infrastructure
Kustomization. Plan and test cleanup before any live application; this stage
cannot demonstrate kernel ECMP or packet forwarding.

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
