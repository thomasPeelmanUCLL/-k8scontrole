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

The rollback baseline denies route imports and exports and starts bgpd with `-n`.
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
runs. At that time, `198.18.0.1/32` was approved only for an isolated test.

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
The cause remains unverified.

The opt-in test resources remain in
[tests/bgp-route-test](../../../tests/bgp-route-test/). On 2026-12-29 Flux
reported applying revision `f1eeb18`, and the IPv4 peer showed a selector for
advertisements labeled `bgp-test=isolated`. Flux later applied revision
`3833104`, and the live IPv4 peer no longer showed that selector.
The test Service disables NodePort allocation and passed a separate
server-side dry run. The test resources are not part of Flux's infrastructure
Kustomization. Their earlier tests do not establish end-to-end forwarding.

The operator selected `198.18.0.1/32` for an internal Gateway Service
address. The repository configures an IPv4 pool and advertisement restricted
to `platform-gateway/cilium-gateway-shared`, and the activated
`bgp-gateway-routing-k8s-lb-1` stage permitted only that prefix from the nodes
and requested five ECMP paths. The prepared `k8s-lb-1` target retains this
configuration: it allows kernel route installation and does not start bgpd
with `-n`. IPv6 imports and all BGP exports remain denied; the API HAProxy
configuration is unchanged.

The address is from the benchmarking range, not a public Internet address.
An external-facing path to the FRR VM, forwarding or proxying for the
Gateway protocols, return traffic, and failover still require verification.
Avoid running the old isolated test pool at the same time: it overlaps this
single-address pool.

On 2026-12-29 Flux applied revision `eb16903` and the shared Gateway Service
received `198.18.0.1`. A Nix build and FRR syntax check passed for the new
router target. During a temporary activation, FRR reported five equal-cost
paths and Linux installed five next hops for the Gateway IP. An HTTP request
from the router to that IP, using the Shores Gateway hostname, returned 200.
The baseline was restored and the watchdog stopped. A subsequent persistent
activation verified the same five kernel next hops and an HTTP 200 response;
the rollback watchdog was stopped. That test did not verify external clients,
TCP or UDP forwarding, or node-failure recovery.

## Intended change

The operator selected the existing FRR VM as the external entry point.
Public reachability, forwarding or proxying for each required protocol,
return traffic and node-failure recovery still need verification. Do not
assume an IPv6 subnet is available for Service addresses.

The former `bgp-gateway-http-k8s-lb-1` target enabled an HTTP test listener
on the VM's IPv4 port 18080, proxying to the Gateway Service address. It
opened that port on the VM but did not configure CloudStack. The listener was
activated persistently and is included in the prepared normal load-balancer
target; an HTTP request from the VM returned 200. A Windows client
also received HTTP 200 via the public IPv4 address and port 18080, and an
unmatched hostname returned 404. The CloudStack forwarding rule was not
independently inspected.

On 2026-12-29, worker-1 was powered off and restarted for a failover test.
At 14:38:16 UTC the router monitor first observed both a failed ping and
the withdrawal of its `10.1.1.71` next hop; four next hops remained. The
exact power-off and withdrawal times were not measured. A Windows client
made 594 HTTP requests via the public test port: 593 returned 200 and one
timed out at 14:37:36 UTC; the following request succeeded. The timeout's
relationship to the shutdown is unknown. HTTP monitoring ended before the
worker's BGP session returned, so it does not cover the full recovery.
FRR subsequently showed the worker's session established with one prefix;
the kernel route again showed all five next hops. Worker-1 returned to
Ready, with its Cilium agent and Envoy pods both Running and Ready.

For a future failure experiment, the opt-in
[route monitor](../../../tests/bgp-route-test/monitor-route.sh) samples the
kernel route and its next hops every 0.2 seconds. It reports when a change is
first observed, not the exact withdrawal time. The migration demo's
`load_test.py --availability` records public HTTP samples on a stable route.
Both monitors must run before the failure and through recovery, with separate
timestamped output files. Record when the power-off was requested and, if
available, when the VM actually stopped; a request time is not the physical
failure time. Verify clocks and traffic through the selected node, confirm
recovery access and obtain approval before powering it off. A control-plane
failure can also affect API and etcd quorum.

For example, on the router, after fetching the approved revision:

```bash
output="bgp-next-hops-$(date -u +%Y%m%dT%H%M%SZ).csv"
echo "Recording to $output"
( set -C; bash tests/bgp-route-test/monitor-route.sh \
    198.18.0.1/32 10.1.1.237 > "$output" )
```

In another router terminal, inspect the latest rows with `tail -n 5` and the
displayed filename. A `target_present` value of 1 means the sampled kernel
route contains the selected next hop. The script runs until interrupted.
It does not verify which path a request takes, observe FRR's BGP table, or
record the power-off itself.

On the Windows IPv6 client, use a new filename and start the traffic monitor:

```powershell
$file = "failure-results-$(Get-Date -Format 'yyyyMMdd-HHmmss').csv"
Write-Host "Recording to $file"
python .\tests\ingress-gateway-migration\load_test.py --availability `
  --duration 1800 --output $file
```

Verify successful samples before the experiment. Keep recording through
recovery; if the monitor is interrupted or its duration ends too early,
report that explicitly. An interrupted run exits nonzero, but its recorded
samples remain available. Requests are sequential and do not establish that
all traffic remained available.

See [FRR stage](../../../modules/router/bgp-router-stage.nix) and
[target architecture](../../TARGET_ARCHITECTURE.md).
