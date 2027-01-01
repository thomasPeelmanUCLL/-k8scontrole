# Cilium migration history

## Status

On 2026-12-14, all three hosts were switched to Cilium CNI configuration and
the Calico Helm release was uninstalled. Its CRDs were deleted, with IP pools
and tiers initially blocked by finalizers that were subsequently removed.
The Calico CNI binaries, configuration backups, and kubeconfigs were removed
from the three nodes after rebooting them.

On 2026-12-16, the registered nodes reported Kubernetes 1.37.2 and Cilium
agents reported 1.20.5 and `OK`. Kube-proxy replacement remains disabled.
The separate FRR stage is running on the API load-balancer VM, but Cilium BGP
peering and service-IP advertisement are not configured.

The NixOS firewall's reverse-path filter was switched from strict to loose on
all nodes. Afterward, probes on both workers reached the Kubernetes IPv4 API
Service and direct API address; cross-node pod ping passed over IPv4 and
IPv6, and an IPv4 DNS query succeeded. This strongly implicates strict
reverse-path filtering, although other traffic and policy behavior still need
validation. The Kubernetes API Service is IPv4-only.

Flux reconciliation resumed on `feat/cilium-migration`; its controllers and
Kustomizations reported Ready. Worker 2 was uncordoned and all three nodes
reported Ready. The API server had periodic restarts during the migration;
whether the issue is fully resolved remains unverified.

## Historical migration record

Everything below records the state and decisions during the 2026-12-14
migration, not the current cluster. The Calico manifests and staged host
profiles it references are no longer retained in this branch. Do not run its
commands as a current recovery or cutover procedure. Cilium repository paths
shown below use the current directory name, not necessarily the name in use
when the commands were recorded.

This is a migration on `feat/cilium-migration`. On 2026-12-14 the
operator manually applied the secondary-mode Cilium HelmRepository,
HelmRelease, and values ConfigMap. A subsequent check showed HelmRelease
`Ready=True`, all three Cilium agents and Envoy pods and both operator pods
Running and Ready, all nodes Ready, and Calico node pods Running.
Secondary-mode health probes passed before the first node takeover.

The operator subsequently approved takeover of worker 2 only. Worker 2 was
cordoned, drained, labeled, and rebooted with Cilium as its CNI; it remains
cordoned. A test pod received Cilium IPv4 and IPv6 addresses. Calico-to-Cilium
ICMP passed, but Cilium-initiated ICMP to Calico pods and nodes failed in both
families; DNS, API, and website Service requests from the Cilium pod also
timed out. The cause remains under investigation. The operator approved an
immediate full cutover despite the risk of a cluster-wide outage and untested
recovery; switching all nodes has not been shown to fix this failure. Calico
remains active on the other nodes; Cilium policy enforcement was disabled
before the failed upgrade described below.
At 18:40 UTC, the API server stopped and certmgr again reported certificate
refreshes due to changed DNS names; the API restarted at 18:41 and readiness
later passed. etcd logged slow ReadIndex responses. The cause is not confirmed.

The subsequent full-Cilium Helm upgrade timed out with one of two operator
replicas pending. Worker 1 already hosted an operator using the required host
ports, worker 2 was cordoned, and control 1 had an untolerated `unschedulable`
taint. The proposed operator toleration allows placement on control 1 while
leaving worker 2 cordoned; it has not yet been applied or verified. The failed
upgrade changed the Cilium ConfigMap, so effective agent configuration must
be verified rather than inferred from the previous release.

On 2026-12-14, directory listings from control 1, worker 1, and a host
reporting hostname `k8s-01` each showed `10-calico.conflist` and
`calico-kubeconfig`, with no Cilium CNI configuration listed. The third host
was subsequently identified by its IPv4 address as worker 2.

The first Cilium agent status check returned `OK` on control 1 and worker 2,
but worker 1 reported that the Kubernetes API Service at `10.96.0.1:443`
refused its connection. Each agent listed only reserved host and health
endpoints, with enforcement disabled. Do not treat secondary mode as healthy
until the API connectivity issue and end-to-end traffic are checked.
The next worker 1 status check returned `OK`, and API readiness and all nodes
were healthy at that instant. Certmgr logged repeated DNS-name refreshes and
an addon-manager notification failure around the same time; the exact cause
of worker 1's transient refusal is not confirmed.

On 2026-12-14, all three Cilium health reports showed cross-node IPv4 and IPv6
health-endpoint ICMP and HTTP connectivity passing, but host HTTP probes to
TCP 4240 timed out between nodes in both address families. Local host HTTP
probes passed, and each report showed only 1/3 nodes reachable overall.
Control 1 and worker 1 had Cilium listeners on TCP 4240, but their IPv4 and
IPv6 NixOS firewall chains lacked an allow rule. The peer-restricted update
was subsequently applied on all three nodes. All three agents then reported
3/3 reachable, with IPv4 and IPv6 host and health-endpoint ICMP and HTTP
probes passing. These results do not prove application connectivity.

The live Flux GitRepository still tracks `feat/calico-dual-stack`; its
infrastructure Kustomization does not own the manually applied Cilium
resources. Flux's Helm controller reconciles the manually applied HelmRelease.
The proposed GitRepository manifest points to `feat/cilium-migration`, but
changing only the local Git checkout will not deploy the cutover. The live
source must first be switched to that branch after the changes are published.

The proposed repository configuration selects Cilium for the normal NixOS
host profiles and Flux infrastructure, and removes Calico from active Flux
resources. The `cilium-stage-<host>` profiles retain both CNIs' host firewall
rules. The Cilium profile trusts `lxc+` pod interfaces and allows UDP 8473
and TCP 4240 only from configured peers. This host trust broadens pod access
to the host and has not been shown to fix the connectivity failure.

The proposed Cilium cluster-pool uses `10.245.0.0/16` and
`fd73:7ab4:1c90:300::/56`; kube-proxy uses these ranges. The controller
manager retains the old Calico ranges for existing Node PodCIDR allocations,
while Cilium allocates pod addresses independently. This combination has not
been validated on the live cluster.

The proposed Helm values enable exclusive CNI configuration and Cilium's
default policy enforcement. The unmanaged-pod watcher defaults to selecting
CoreDNS pods, not all workloads; existing Calico pods must be recreated on
Cilium separately. Flux pruning can uninstall Calico and delete its CRDs and
custom resources, including Calico-specific policies. Those policies are not
automatically translated to Cilium. Kubernetes NetworkPolicies will be
enforced by Cilium and may affect connectivity. Reconciliation may trigger
CoreDNS restarts before all nodes are ready. Once the source is switched, Flux
can reconcile and prune resources automatically; publishing the branch alone
does not switch the live source.

## Historical network snapshot

- Kubernetes: 1.36.3.
- Calico: 3.33.1, dual-stack, VXLAN on UDP 4789.
- Calico pod ranges: IPv4 `10.244.0.0/16`, IPv6
  `fd73:7ab4:1c90:100::/56`.
- Service ranges: IPv4 `10.96.0.0/16`, IPv6
  `fd73:7ab4:1c90:200::/112`.
- Containerd CNI paths: `/var/lib/cni/bin` and `/var/lib/cni/net.d`.
- Draft Cilium pod ranges: IPv4 `10.245.0.0/16`, IPv6
  `fd73:7ab4:1c90:300::/56`; the CloudStack administrator verbally confirmed
  no upstream route conflicts for these candidate ranges.
- Draft Cilium VXLAN tunnel: UDP 8473. The CloudStack instance network is
  reported to allow this traffic; staged NixOS rules restrict it to node peers.
- CloudStack console inspection on 2026-12-14 confirmed all three node NICs
  attach to the same isolated guest network, `ISW Core Network`, with IPv4
  `10.1.1.0/24` (gateway `10.1.1.1`) and IPv6
  `2001:6a8:2880:1483::/64` (gateway `2001:6a8:2880:1483::1`). The candidate
  Cilium pools do not overlap this attached guest network. The network details
  show static IPv6 routing with
  `2001:6a8:2880:1483::/64` via `2001:6a8:2880:1480:1c01:64ff:fe00:a3`;
  this route is for the guest subnet, not the candidate pod ranges. CloudStack
  reports public and private interface MTUs of 1500. The Public IP Addresses
  tab shows one allocated Source NAT address; it does not show a separate
  public or load-balancer pool.
- The allocated Source NAT address has an active CloudStack load-balancing
  rule named `api-lb` for TCP public port 6443 to private port 6443. Its source
  CIDR list is blank in the provided view, and the backend instance is not
  shown. Verify with the administrator whether it targets the Kubernetes API
  and whether broad source access is intended; do not change the rule during
  this CNI preflight. This public rule does not establish a private VIP or
  Cilium `LoadBalancer` support.
- CloudStack supports assigning secondary private IPs to a guest NIC and
  documents moving private IPs between instances as a use case. The acquired
  address must be configured inside the guest, and this alone does not provide
  automatic VIP failover or confirm that Cilium L2 announcements are supported.
  See the [CloudStack multiple-IP guide](https://docs.cloudstack.apache.org/en/4.22.0.0/adminguide/networking/multiple_ips_on_single_nic.html).
- On 2026-12-14, the user reported that the administrator said the proposed
  secondary-IP reassignment and guest ARP/NDP announcements are allowed.
  Actual behavior, anti-spoofing constraints, and failover remain untested.
- From control 1, 1500-byte IPv4 and IPv6 path-MTU probes to both workers
  succeeded. VXLAN adds 50 bytes of encapsulation overhead, so verify the
  resulting pod MTU during runtime validation; the draft leaves Cilium's MTU
  at its auto-detected default.
- Candidate pool checks also found no overlap with the repository's existing
  pod or Service CIDRs. Check other routed networks before activation.
- Live route tables collected from all three nodes on 2026-12-14 show the
  guest-network/default routes and Calico pod routes, with no explicit routes
  for the draft Cilium pools. This does not reveal routes configured upstream
  in CloudStack. On 2026-12-14, the CloudStack administrator verbally
  confirmed that no reachable networks, VPNs, or static/dynamic routes
  conflict with the draft Cilium pod ranges; no route export or written
  confirmation was provided.
- The live cluster inventory on 2026-12-14 showed all three nodes `Ready`.
  Three standard Kubernetes NetworkPolicies exist in `flux-system`:
  `allow-egress`, `allow-scraping`, and `allow-webhooks`. No PVCs were listed;
  the only PDB was `calico-typha`. The website's two replicas and the Flux,
  ingress, CoreDNS, and Headlamp pods were on worker 1 in this snapshot.
  Confirm worker capacity and policy behavior before any CNI takeover.
- Worker descriptions on 2026-12-14 showed worker 1 allocatable at 8 CPUs
  and 8,030,280 KiB memory, with 550m CPU and 474 MiB memory requested.
  Worker 2 has 4 CPUs and 3,909,256 KiB memory allocatable, with zero CPU
  and memory requested by its two Calico pods. The workers' combined listed
  CPU and memory limits exceed worker 2's capacity; multiple pods have no
  requests or limits. Requested resources are not actual utilization, so this
  snapshot does not establish failover capacity. Both nodes were Ready but
  showed repeated RegisteredNode events; investigate alongside the previously
  observed high Flux and Tigera operator restart counts before migration.
- A later pod inventory showed Helm controller at 761 restarts and the Tigera
  operator at 295; both were Running. Helm controller's last termination was
  exit code 1, with recent BackOff and failed health-probe events. The cause
  remains unknown; inspect previous container logs and Flux reconciliation
  status before migration.
- Previous logs showed both Helm controller and Tigera operator receiving
  connection refusals from the Kubernetes API Service at `10.96.0.1:443`
  around 2026-12-14 16:05-16:06 UTC; Tigera lost its leader-election lease.
  Flux Kustomizations and HelmReleases were Ready at the later check. The
  underlying API Service/backend failure and recurring restarts are not yet
  diagnosed.
- A subsequent API `/readyz` check passed, including etcd readiness; the
  Kubernetes Service EndpointSlice listed control 1 at `10.1.1.237:6443`.
  Control 1's API server, etcd, and kube-proxy systemd units were running.
  These current checks do not explain the earlier connection refusals.
- Warning-and-higher journal queries for control 1's API server and etcd and
  worker 1's kube-proxy returned no entries during 16:03-16:08 UTC. This does
  not rule out service lifecycle events or information-level diagnostics.
  An unfiltered query included etcd JSON warning messages at 16:06:55-16:06:56
  for slow requests; journal priority filtering did not expose them. The
  100-line limit cut off earlier entries, so the log does not establish the
  cause of the earlier connection refusals.
- Later restart counts increased to 764 for Helm controller and 296 for the
  Tigera operator; both were Running. Investigate this recurring instability
  before migration.
- API server logs around 16:06:34-16:06:53 UTC show etcd request timeouts and
  slow recovery, including HTTP handler timeouts. Helm controller's most
  recent previous container again reported an API Service connection refusal
  at 16:37 UTC. The etcd timeouts occurred after the earlier 16:05 UTC
  refusal; a shared underlying cause has not been established.
- Systemd logged successful API server deactivation at 16:06:12 and 16:37:13
  UTC, approximately 31 minutes apart. These entries do not identify what
  triggered the deactivations, and the reported connection refusals began
  before them. The queried kernel log showed no matching OOM, I/O-error, or
  blocked-task messages; current memory and disk availability appeared
  adequate, but do not describe the earlier incident windows.
- Around the second interruption, systemd stopped kubelet at 16:36:50 UTC,
  stopped and started the API server at 16:37:13, then started the controller
  manager, scheduler, and kubelet. The addon manager failed once before
  starting. No cause was identified from the service definition or the
  displayed systemd timers; inspect the wider journal before changing units.
- At 16:36:50 UTC certmgr logged that `kubeletClient` needed refresh because
  the spec DNS name had changed, immediately before kubelet was stopped.
  At 16:37:13 certmgr reported that `addonManager` PKI was persisted but
  its notification command failed, and scheduled its next check in 30 minutes.
  These events coincide with the restart cycle; the underlying certificate
  refresh and notification failure still need investigation.
- Calico-specific policy queries on 2026-12-14 found three namespaced
  `NetworkPolicy` resources: `calico-system.default-deny`,
  `calico-system.kube-controller-access`, and `kube-system.cluster-dns`. No
  Calico `GlobalNetworkPolicy`, `StagedNetworkPolicy`, or
  `StagedGlobalNetworkPolicy` resources were listed. The default-deny policy
  selects Calico-system pods other than the Calico API server for ingress and
  egress; the kube-controller policy allows DNS, selected TCP egress, and
  Prometheus ingress; the cluster-DNS policy allows egress and Calico-system
  ingress before passing other ingress to later policy evaluation.
- Calico tiers collected on 2026-12-14 are ordered `calico-system` (100,
  default Deny), `kube-admin` (1,000, default Pass), `default` (1,000,000,
  default Deny), and `kube-baseline` (10,000,000, default Pass). Calico
  evaluates lower order values first; an applicable tier's default Deny can
  stop evaluation, while Pass continues to a later tier. Policy equivalence
  must account for this tier behavior, not just translate individual rules.
- The cluster has one control plane and two workers; there is no separate
  migration-test cluster.
- On 2026-12-14, the operator stated this is a test environment, accepted
  potential data loss, and declined to require a backup before proceeding.
  Backup and restore have not been verified.

## Gates before creating an activatable Cilium release

The following checklist and staged sequence record the original safer plan,
not the operator-approved immediate cutover. Some gates remain unmet, and the
current repository values no longer describe the secondary-mode installation.
The historical commands below are not an executable cutover runbook.

1. The node NICs' CloudStack guest network and upstream routing have been
   checked and do not conflict with the candidate pod ranges. Confirm no
   DHCP ranges or load-balancer pools overlap them.
2. The 1500-byte path-MTU probes passed from control 1 to both workers. Verify
   pod MTU and cross-node traffic after Cilium starts.
3. Determine whether the CloudStack network offers a private load balancer/VIP,
   permits guest ARP/NDP announcements, or provides a BGP peer. Do not assume
   that a Cilium `LoadBalancer` IP is reachable merely because Cilium allocates
   it.
4. Review workload replicas, disruption budgets, storage, and recovery access;
   the only available environment is the current cluster.
5. Validate the exact dual-stack Calico-to-Cilium migration configuration.
   The live cluster has Kubernetes NetworkPolicies in `flux-system` and
   Calico-specific policies, including a `default-deny`. Cilium 1.20.5's
   migration guide specifies `policyEnforcementMode: never` during migration:
   this disables Cilium policy enforcement on Cilium endpoints even when
   selected by policy. The guide says an existing NetworkPolicy provider is
   not a tested migration case and recommends a trial migration. The operator
   subsequently approved immediate full cutover despite these risks. Replacement
   policies and policy behavior still need validation.

## Pre-activation checklist

Do not apply `CiliumNodeConfig` or migrate a node until the applicable gates
have recorded evidence and the operator agrees to proceed. A successful Helm
render or node reboot is not sufficient proof that the migration is safe.

On 2026-12-14, the operator accepted the known risks for a secondary-mode
installation on this test cluster, including API instability and no verified
backup. This is an explicit exception to the pre-activation checklist, not
confirmation that its remaining checks passed. The operator later separately
approved worker 2 takeover, accepting the temporary policy exposure and
unrehearsed rollback; further nodes require separate approval.

### 1. Routing and addresses

- [x] Confirm all three node NICs attach to `ISW Core Network`
  (`10.1.1.0/24`, `2001:6a8:2880:1483::/64`); neither CIDR overlaps the
  candidate Cilium pod ranges.
- [x] Export the live route tables from every node; no explicit route for the
  candidate Cilium pod ranges appeared.
- [x] The CloudStack administrator verbally confirmed that no reachable
  networks, VPNs, or static/dynamic routes conflict with the candidate ranges
  (`10.245.0.0/16` and `fd73:7ab4:1c90:300::/56`); no route export was provided.
- [ ] Ask the administrator whether any separate DHCP, load-balancer, or
  future cluster address pools overlap the candidate pod CIDRs. The guest
  network CIDRs and the single allocated Source NAT address do not overlap;
  the Public IP Addresses tab does not expose a full pool/range.
- [ ] Confirm CloudStack permits VXLAN UDP 8473 between the node addresses.
  Keep source-restricted IPv4 and IPv6 host rules for the current peer set.
- [x] Apply the updated staged host targets one node at a time to allow Cilium
  health-check TCP 4240 from the same known peers, then verify both firewall
  families and cross-node health before proceeding.
- [x] Record the provider interface MTU as 1500; IPv4/IPv6 1500-byte node path
  probes from control 1 to both workers succeeded.
- [ ] Retest pod-to-pod, pod-to-Service, and pod-to-node paths after Cilium is
  running, accounting for VXLAN overhead.
### 2. Load balancing and ingress

- [ ] Verify the `api-lb` rule's backend and intended source access with the
  CloudStack administrator. The provided table showed an active TCP 6443 rule
  with no source CIDR list, but did not show its backend.
- [ ] Determine whether CloudStack exposes private LB/VIP or supports VRRP,
  or BGP. The administrator reports secondary-IP reassignment and guest
  ARP/NDP are allowed; test both address families and failover before
  treating an address as a cluster VIP.
- [ ] Verify that a provider VIP, if used, is reachable from NPM and all
  intended client networks. Do not enable Cilium `LoadBalancer` advertisement
  until this is proven.
- [ ] Keep Cilium kube-proxy replacement and Service VIP advertisement disabled
  in this migration phase.
- [ ] Run an ingress rollback check against the existing NPM/NodePort path
  before and after a worker takeover.

### 3. Workload and recovery readiness

- [ ] Record each workload's replicas, PDB, PVC claims, storage class,
  disruption dependencies, and node placement.
- [ ] Confirm both workers have enough schedulable capacity for failover.
- [ ] Confirm a verified recovery path for SSH, host rebuild, kubeconfig,
  Calico rollback, and repository checkout from each node.
- [ ] Take provider-level VM snapshots or another approved recovery snapshot
  immediately before the maintenance window.
- [ ] Require a clean etcd and Kubernetes API health check before migration
  and after every node; do not proceed if either is degraded.

### 4. Policy equivalence

- [ ] Export every Kubernetes `NetworkPolicy`, Calico `NetworkPolicy`,
  `GlobalNetworkPolicy`, tier, and Calico-specific endpoint policy:

```sh
kubectl get networkpolicies.networking.k8s.io -A -o yaml
kubectl get networkpolicies.projectcalico.org -A -o yaml
kubectl get globalnetworkpolicies.projectcalico.org -o yaml
kubectl get tiers.projectcalico.org -o yaml
```

- [ ] Map the current Calico tier order and default actions to Cilium behavior.
  Do not translate only individual allow/deny rules.
- [ ] Plan to preserve or recreate every standard Kubernetes NetworkPolicy in
  `flux-system` after migration. Cilium's documented migration procedure
  disables Cilium enforcement during migration; obtain explicit approval for
  that temporary exposure before using it.
- [ ] Decide what happens to Calico-only policies that have no Kubernetes
  NetworkPolicy equivalent. Provide a tested Cilium-native replacement or
  preserve Calico until it can be migrated safely.
- [ ] Test DNS, ingress, egress, Prometheus scraping, webhook traffic,
  Calico-system traffic, and explicit deny behavior on Cilium endpoints.
- [ ] Keep Calico installed until policy behavior and workload connectivity
  have passed, rather than assuming cross-provider policy compatibility.

### 5. Draft manifest validation

- [ ] Run `nix flake check` and verify the staged Cilium host targets still
  build.
- [ ] Render all active and draft Kustomizations:

```sh
kubectl kustomize platform/reconciliation/infrastructure
kubectl kustomize platform/cilium
kubectl kustomize platform/cilium/node-config
```

- [ ] Render the pinned Cilium chart and compare it with the checked-in values:

```sh
helm repo add cilium https://helm.cilium.io/
helm repo update cilium
helm template cilium cilium/cilium \
  --version 1.20.5 \
  --namespace kube-system \
  --values platform/cilium/values.yaml
```

- [ ] Resolve the draft's difference from Cilium's documented migration
  setting `policyEnforcementMode: never`, and record explicit approval of the
  policy-enforcement tradeoff before using that setting.
- [ ] Verify Cilium CRDs are applied before Cilium or the per-node config.
- [ ] Do not enable the draft overlay in `platform/reconciliation/infrastructure/kustomization.yaml`
  until all preceding gates pass.

### 6. Maintenance-window gate

Migrate at most one worker in the first window, then wait for all of these
after the node has taken over:

- [ ] Node and Cilium agent status are healthy.
- [ ] Calico is still installed on nodes that have not taken over.
- [ ] IPv4/IPv6 DNS resolves from the workload namespace.
- [ ] IPv4/IPv6 pod-to-pod and pod-to-Service traffic passes.
- [ ] Existing ingress, egress, policy, webhook, metrics, and application flows
  pass their test cases.
- [ ] All workloads scheduled on the migrated node are healthy.
- [ ] A one-node rollback has been rehearsed and remains possible.

Do not migrate the control plane or remove Calico until all workers and
control-plane behavior have passed under Cilium. No separate migration-test
cluster currently exists, so the first activation is a controlled live-cluster
change and requires explicit operator approval.

## Migration sequence

1. Apply the `cilium-stage-<host>` NixOS target to one node at a time to allow
   UDP 8473 from the known node peers. It retains Calico; verify node and
   Calico health after each host.
2. Install Cilium in secondary mode with the distinct pod range and overlay.
   Keep Calico installed, keep kube-proxy replacement and service VIP
   advertisement as separate later changes, and use per-node CNI configuration.
3. During a maintenance window, migrate one worker at a time. Verify node
   readiness, cross-overlay connectivity, IPv4/IPv6 DNS and Services, ingress,
   egress, and workload health before proceeding. Migrate the control plane
   last.
4. Remove Calico only after all nodes and pods are confirmed on Cilium. Restore
   any required network-policy behavior as a separate change.
5. Design the stable private API endpoint, HA PKI, and three-member etcd
   topology before activating control planes 2 and 3. Keep this endpoint
   independent of Cilium's service-LB feature.
6. Add workload `LoadBalancer` services only after confirming the CloudStack
   network path. Use provider LB/VIP where available; evaluate Cilium L2 or BGP
   only when their network prerequisites are verified.

## Host firewall-only stage

Run these commands only from a checkout containing the updated staged targets.
The targets retain Calico and allow source-restricted UDP 8473 and TCP 4240
from known node peers. The updated targets were applied on all three nodes.

### Status

- `k8s-worker-1`: applied and verified on 2026-12-14; IPv4 and IPv6 rules for
  UDP 8473 and TCP 4240 are present.
- `k8s-worker-2`: applied and verified on 2026-12-14; IPv4 and IPv6 rules for
  UDP 8473 and TCP 4240 are present.
- `k8s-control-1`: applied and verified on 2026-12-14; IPv4 and IPv6 rules for
  UDP 8473 and TCP 4240 are present.

Afterward all nodes were Ready, both Calico and Cilium daemonsets were 3/3
Ready, and each Cilium agent reported 3/3 nodes reachable.

Before node takeover, temporary Calico-managed pods on both workers passed
cross-worker IPv4 and IPv6 ICMP in both directions. From both pods, the API
Service returned HTTP 200 over IPv4, the website Service returned HTTP 200
over IPv4 and IPv6, and the IPv4 and IPv6 DNS Service addresses answered A
and AAAA queries for the website. The temporary pods were removed. These
checks do not validate Cilium-managed workloads or policy enforcement.

### Worker 2 (completed)

On `k8s-worker-2` (`10.1.1.154`), from the repository root:

```sh
sudo nixos-rebuild dry-activate --flake .#cilium-stage-k8s-worker-2
sudo nixos-rebuild switch --flake .#cilium-stage-k8s-worker-2
sudo iptables -S nixos-fw | grep -E -- '--dport (4240|8473)'
sudo ip6tables -S nixos-fw | grep -E -- '--dport (4240|8473)'
```

From control 1, verify node and Calico health before continuing:

```sh
sudo kubectl get nodes
sudo kubectl get pods -A | grep -E 'calico-node|tigera'
```

### Last: control plane 1 (completed)

From the repository root on `k8s-control-1`:

```sh
sudo nixos-rebuild dry-activate --flake .#cilium-stage-k8s-control-1
sudo nixos-rebuild switch --flake .#cilium-stage-k8s-control-1
sudo iptables -S nixos-fw | grep -E -- '--dport (4240|8473)'
sudo ip6tables -S nixos-fw | grep -E -- '--dport (4240|8473)'
sudo kubectl get nodes
sudo kubectl get pods -A | grep -E 'calico-node|tigera'
```

The Cilium HelmRelease is installed, and the per-node takeover config currently
selects worker 2. Do not select another node without further approval. If a
host's firewall change causes trouble, restore its Calico-only firewall target,
for example on worker 2:

```sh
sudo nixos-rebuild switch --flake .#k8s-worker-2
```

This restores only the host firewall target; it does not roll back the CNI.

Do not apply the node takeover config or migrate a node until its gates are
resolved and the operator explicitly approves.
