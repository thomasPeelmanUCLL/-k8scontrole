# Production-readiness worklist

This document tracks the remaining work for the `lab` Kubernetes cluster. It
is a worklist, not a production-readiness certification.

Last live validation: 2026-12-17 (Cilium API configuration and node health).
The other observations below are from earlier checks and have not all been
rechecked since then. This document does not itself verify the live cluster.
See the [platform layer guides](docs/layers/README.md) for how the parts fit
together and the [target architecture](docs/TARGET_ARCHITECTURE.md) for the
intended end product.

## Where we are now

- **Cluster:** all three control planes and two workers are registered and were
  Ready at the latest check. All five were switched to kube-proxy-free NixOS
  configurations. Three etcd voters are running; a
  controlled loss and recovery of the control-2 etcd service was tested.
  Control-1's kubelet proxy health check for control-2 passed after deploying
  the hostname mapping on control-1.
- **Networking:** Cilium replaced Calico. Basic cross-node IPv4 and IPv6 pod
  connectivity and IPv4 API access passed. All five Cilium agents reported
  replacement enabled via the per-node override during rollout. Flux has
  since reconciled global replacement and all five agents report it enabled.
  Worker-1 retained replacement after an agent restart without the override;
  the remaining nodes have not been retested independently.
  Kubernetes/Cilium version compatibility and broader connectivity require
  validation.
- **Router:** FRR is active on the HAProxy VM. All ten IPv4 and IPv6 sessions
  for the five nodes are established; FRR showed zero accepted and sent
  prefixes and no BGP kernel routes. The staged policy denies all BGP routes
  and bgpd cannot install BGP routes into the kernel. Flux applied the Cilium
  BGP setting and the operator registered its BGP CRDs after a restart.
  Worker-2's restarted Cilium agent
  initially waited for those CRDs, then recovered. All five agents report
  healthy with BGP controllers started. No Cilium advertisements are
  configured.
- **Application traffic:** the existing HTTP/HTTPS path uses Nginx Proxy
  Manager and ingress-nginx NodePorts. The repository configures a Cilium
  shared Gateway and cert-manager. Flux reported their configuration applied,
  but Gateway status and traffic and cert-manager operation are unverified.
  Cilium LoadBalancer address pools and BGP advertisements are not configured.
  cert-manager 1.21's published supported Kubernetes range ends at 1.36; this
  cluster runs 1.37.2 and the operator accepted the compatibility risk.
- **Planned network:** the operator expects a separate L2 network with
  OPNsense and one public IPv4. Its addresses, upstream connection, IPv6
  allocation and VM attachment are not yet confirmed. It is not deployed or
  reflected in this repository.
- **API availability:** HAProxy was reloaded with all three API backends.
  The Kubernetes API Service now lists all three endpoints, a probe pod
  reached each API directly, and six `/readyz` requests through HAProxy passed
  after reload. End-to-end failover is not verified, and the
  shared FRR/HAProxy VM is a single point of failure.

## Remaining work toward the target

These are planned steps, not completed tests. Sequence changes carefully,
preserve the existing application path, and verify live state before each
change.

1. **Resolve network prerequisites.** Prepare the planned
   [OPNsense network migration](#opnsense-network-migration), including
   non-overlapping IPv4 service addresses and, if available, an approved
   routed IPv6 range. Check upstream routing, anti-spoofing, forwarding,
   firewall rules and return
   paths between clients, FRR and the nodes. A Kubernetes LoadBalancer service
   address is separate from a VM address; allocating it does not make it
   reachable. The operator reports an isolated dual-stack CloudStack network
   with static IPv6 routing; the listed guest `/64` route does not establish
   that Service addresses can be routed through FRR.
2. **Validate Cilium and BGP.** Validate the Kubernetes/Cilium version
   combination, replacement and its recovery path. Inspect the live
   migration labels, `CiliumNodeConfig` and Flux
   Kustomizations before deciding whether any migration resources can be
   removed. Verify pod connectivity after the Cilium agent rollout. Only after
   the service ranges and traffic path are approved, allow the intended routes
   and kernel installation; verify route
   filtering, ECMP and service reachability from outside Kubernetes.
3. **Build the shared edge.** Select and deploy a Gateway implementation that
   meets the HTTP, TCP and UDP requirements. Configure explicitly allowed
   namespaces and at least one cross-namespace `ReferenceGrant` in the
   referenced resource's namespace; test that unauthorized attachments are
   rejected. Choose the cert-manager issuer, DNS ownership and challenge
   method, then test issuance and renewal. Design the public TCP/UDP paths
   separately; do not assume Nginx Proxy Manager handles UDP.
4. **Prove the migration and failure behavior.** Migrate an existing Ingress
   application while a continuous load test measures downtime. Power off a
   traffic-serving node, measure route withdrawal and failed requests, tune
   the configuration and repeat. Keep reproducible scripts and record results,
   decisions, alternatives, issues and AI use. Explain the choices of Cilium
   BGP versus MetalLB, BGP versus Layer 2, and the Gateway implementation.
5. **Make the result reproducible.** Document and demonstrate a clean rebuild
   from Git, including credential bootstrap, and confirm the GitHub classroom
   repository requirement. After the Nix check refactor, run
   `nix flake check --no-build` on a suitable Linux host; a successful result
   has not yet been recorded.
6. **Automate NixOS updates.** Design a central builder that automatically
   pulls the approved Git revision, builds each VM's correct NixOS target and
   transfers the results for switching on the VMs. Decide how changes are
   approved, rolled out one host at a time, checked for health and rolled back
   on failure. Plan secure deployment credentials and builder recovery.
   Preserve the active staged targets, especially on control-2, control-3 and
   the FRR/HAProxy VM. This automation is not configured in the repository;
   any manual VM-side setup has not been checked.

Production hardening remains separate from proving the assignment: backups and
restore, certificate renewal and recovery, API stability, monitoring, access
controls and broader failure testing are detailed in
[Remaining work](#remaining-work) below.

## OPNsense network migration

This is preparation, not a deployment. Preserve the existing working cluster,
API and application paths until the new path and rollback are tested.

1. **Inventory the new network.** Confirm the L2 network and hypervisor
   attachment, OPNsense WAN/LAN interfaces, management access, LAN addressing
   and DHCP or static reservations. Determine whether the single public IPv4
   is assigned to OPNsense or forwarded/NATed upstream, and record upstream
   gateway, allowed ports and any provider firewall or anti-spoofing limits.
   Confirm whether an IPv6 prefix is delegated or routed, its size and gateway.
2. **Choose the topology and ranges.** Decide whether VMs retain their current
   NICs and gain a second NIC, or move to the new network. Choose LAN and
   Kubernetes LoadBalancer pools that do not overlap each other or the existing
   node, pod and ClusterIP ranges. Reserve Service IPs separately from DHCP.
   Initially consider keeping the existing FRR VM and routing the Service
   pool to it from OPNsense; assess FRR on OPNsense separately, including BGP
   filtering, IPv4/IPv6 ECMP and operational ownership.
3. **Plan changes and recovery.** Inventory the effects of any node or
   load-balancer address changes on `cluster-vars.nix`, node interfaces and
   routes, firewall allowlists, HAProxy, API endpoint, kubelets, etcd member
   URLs, PKI SANs and issuer access, Cilium BGP peers, Flux and existing
   application paths. Prepare console access and a tested rollback; sequence
   control-plane changes one node at a time while preserving etcd quorum.
   Do not assume changes to etcd member addresses or certificates are safe
   without their own validated procedure.
4. **Build and verify the network.** Test management access, WAN and LAN
   connectivity, DNS, MTU, firewall behavior and return routes before
   migrating nodes. Check that the selected addresses are reserved and that
   the network permits forwarded traffic. Back up OPNsense configuration
   securely and decide how to reproduce it without committing secrets.
5. **Enable a narrow Service test.** Configure an approved test pool and
   Cilium advertisement, permit only intended prefixes in FRR and enable
   kernel route installation in a controlled change. Add the OPNsense route
   to FRR, then test a private Service from outside Kubernetes, including
   route withdrawal, ECMP and return traffic. Keep the existing HTTP path
   until the new path is proven.
6. **Test public entry.** Configure only approved OPNsense firewall and
   IPv4 port forwards, plus upstream forwarding if required. Test TCP and UDP
   separately, document the role of NPM, and validate HTTPS certificates.
   If IPv6 is available, validate public routing and firewall rules separately.
   Record failure behavior and rollback before switching production traffic.

## Kube-proxy replacement preparation

On 2026-12-17, Cilium's live configuration and control-1 agent reported
replacement disabled; the NixOS kube-proxy service on control-1 was active.
The same service was active on worker-2. An authenticated direct API `/readyz`
request through `10.1.1.248:6443` succeeded from control-1; a worker-2
reachability check succeeded without verifying TLS. Flux applied the direct
API setting, and all five agents showed that endpoint in their environment
and reported `OK`. All nodes were Ready. The DNS ClusterIP and ingress
NodePorts remain important validation targets.

Before the rollout, no node had the
`io.cilium.migration/kube-proxy-replacement=true` label. Both CoreDNS
replicas were on worker-2, so worker-1 is the
initial canary candidate. The repository prepares a label-selected
`CiliumNodeConfig` which Flux applied before rollout. A temporary
`kube-proxy-free-canary-k8s-worker-1` NixOS target disabled kube-proxy only
on worker-1. On 2026-12-17, the user built that target, the normal worker-1
target and the canary assertions on worker-1. Its dry activation would stop
kube-proxy, restart certmgr and reload dbus-broker. Before activation, the
running system path differed from the newly built normal target, but the
normal target's dry activation showed no service changes. At that time,
worker-1's running system matched its system profile, generation 24. The
canary's certmgr unit points to a different configuration;
the evaluated certificate names show that `kubeProxyClient` is removed while
`kubelet` and `kubeletClient` remained. JSON hashes for both retained certificate
configurations matched between the normal and canary targets. Rollback has not
been tested.

On 2026-12-17, a later check showed all five nodes and Cilium agents Ready,
with no replacement label on any node. Both CoreDNS replicas and the sole
ingress-nginx controller were on worker-2. From the worker-1 host, kubelet,
kube-proxy and certmgr were active, and HTTP requests to the ingress ClusterIP
and worker-1 NodePort both returned 200. A temporary pod selected onto
worker-1 resolved the Kubernetes Service through CoreDNS and reached the
ingress IPv4 ClusterIP. Both the worker-1 host and a temporary pod on that
node reached the ingress IPv6 ClusterIP `fd73:7ab4:1c90:200::12f6`. The
external application path was confirmed by the user before rollout.

Worker-1's Cilium agent reported `KubeProxyReplacement: False`, healthy
controllers and both IPv4 and IPv6 BGP peers established with no prefixes.
An unauthenticated `/readyz` request from worker-1 to the direct API endpoint
returned HTTP 200 with TLS verified against the repository's Kubernetes CA.

After the user confirmed the NPM path and accepted a brief disruption,
worker-1 was labeled for the per-node override and its Cilium pod was
recreated on 2026-12-17. The new pod became Ready, reported replacement
enabled on `ens3`, and showed both BGP peers established with no prefixes.
Cilium listed DNS, ingress IPv4 and IPv6 ClusterIP, and ingress NodePort
entries with active backends. While kube-proxy was still active, worker-1
host requests to the ingress NodePort and IPv6 ClusterIP returned HTTP 200.
A temporary pod on worker-1 resolved the Kubernetes Service through CoreDNS
and reached the ingress IPv4 and IPv6 ClusterIPs. The user then switched the
kube-proxy-free NixOS target on worker-1; the switch reported kube-proxy
stopped and certmgr restarted. After the switch, systemd reported kube-proxy
not found and inactive, kubelet and certmgr active, Cilium replacement
enabled, and both BGP peers established. Host requests to the ingress NodePort
and IPv6 ClusterIP returned HTTP 200. A temporary worker-1 pod resolved the
Kubernetes Service and reached the ingress IPv4 and IPv6 ClusterIPs.
The post-switch NAT inspection counted 40 IPv4 and 24 IPv6 `KUBE-` chains,
including 18 and 9 service/NodePort rules respectively. Their presence means
the traffic tests alone do not prove all flows use Cilium. Post-switch
external-path validation remained pending before worker-2's rollout.

Kubernetes' `kube-proxy --cleanup` is not limited to iptables: its 1.37.2
implementation also attempts IPVS and nftables cleanup, including flushing
IPVS services if IPVS is available. The worker-1 inspection showed no readable
IPVS table or dummy interfaces; non-`KUBE-` jumps to `KUBE-` chains were
from built-in chains. The previous kube-proxy unit used the same Kubernetes
1.37.2 package as the normal worker-1 target. The user ran that binary with
`--cleanup` on worker-1; it exited successfully, and subsequent host IPv4
NodePort and IPv6 ClusterIP requests returned HTTP 200. Post-cleanup rule
removal and pod traffic remain to be verified.

The normal worker-2 target is configured to disable kube-proxy without an
additional staging target. Its build and assertions passed on 2026-12-17; dry
activation showed kube-proxy stopping and certmgr restarting. Worker-2's new
Cilium pod reported replacement enabled and healthy controllers. Its initially
unreachable health daemon recovered, all five nodes were reachable through
Cilium health, and both BGP peers established. Worker-2's NixOS generation was
9 before the target was switched. The switch and kube-proxy cleanup succeeded;
kubelet and certmgr were active, and host IPv4 NodePort and IPv6 ClusterIP
requests returned HTTP 200. A worker-2 pod passed DNS and IPv4/IPv6 ingress
ClusterIP checks; kubectl reported an attach timeout and fell back to logs.
Post-cleanup external-path validation remains.

The normal control-1 target is configured to disable kube-proxy without an
additional staging target. Its build and relevant assertions passed on
2026-12-17, and dry activation would stop kube-proxy and restart certmgr.
Generation 33 was current before control-1 was labeled
and its Cilium pod deleted; the immediate readiness wait found no matching
replacement pod. The new pod subsequently became Ready, reported replacement
enabled and both BGP peers established, but initially warned that its health
daemon was unreachable. Health recovered before the control-1 target was
switched and kube-proxy cleanup ran. Afterward etcd, CFSSL, API, controller,
scheduler, kubelet and certmgr services were active, and the API readiness
check returned `ok`.

The normal control-2 and control-3 targets are configured to disable
kube-proxy, with their kubelet and PKI safeguards retained. Both targets and
the relevant assertions built successfully on 2026-12-17. Control-2's dry
activation showed kube-proxy stopping and certmgr restarting. The build also
produced a kernel, so the current and target boot kernels were compared. Both
point to Linux 6.18.67; control-2 was
still running 6.18.60 at the check. Its current NixOS generation was 9.
Control-2 was then labeled and its new Cilium agent reported replacement
enabled and BGP peers established. Its initially disabled health probe later
reported all five nodes reachable. Control-2 was switched and kube-proxy
cleanup succeeded; etcd, API, controller, scheduler, kubelet and certmgr
services were active, and its local API readiness check returned `ok`.
Control-3's dry activation showed kube-proxy stopping and certmgr restarting;
its current and target boot kernels match at 6.18.67, although it was running
6.18.60. Its current NixOS generation was 9. Its replacement Cilium agent
then reported replacement enabled, all five nodes reachable and both BGP
peers established. Control-3 was switched and cleanup succeeded; etcd, API,
controller, scheduler, kubelet and certmgr were active, and its local API
readiness check returned `ok`.

The temporary worker-1 target was removed and its normal target configured to
disable kube-proxy. On worker-1, the normal target and assertions built, and
its system path matched the running canary generation. Its dry activation
showed no service changes.

On 2026-12-17, the requested HelmRelease reconciliation completed
successfully, `cilium-config` showed global `kube-proxy-replacement: true`,
the Cilium DaemonSet reported a successful rollout, and all five nodes were
Ready. All five agents reported replacement enabled and 5/5 cluster health.
Worker-1 had no replacement label when its agent was recreated. The new agent
reported replacement enabled and, after an initial health warning, 5/5 cluster
health. The only other observed CiliumNodeConfig does not set replacement.
The repository no longer includes the temporary replacement override, but
its removal has not yet been verified in the cluster. The remaining agents
have not been restarted without that override.

Cilium supports a
[per-node rollout](https://docs.cilium.io/en/v1.20/configuration/per-node-config/#example-kubeproxyreplacement-rollout),
but its example assumes kube-proxy is a Kubernetes DaemonSet. This cluster
uses NixOS systemd services, and secondary control-plane services are
explicitly enabled in the flake. Do not apply the DaemonSet patch or delete
iptables rules from the upstream example to this cluster.

- Before activation, confirm worker-1 management access and the external
  application path, record the current system generation, and preserve a
  working rollback configuration. Generation 24 was current at the check
  above; do not assume it remains current indefinitely.
- Planned rollback, not yet tested: restore a retained pre-migration NixOS
  generation and confirm kube-proxy and certmgr are active before removing
  the node's Cilium migration label and recreating that node's Cilium agent.
  Verify Service traffic and BGP afterward. Existing connections can break
  during either transition.
- After disabling kube-proxy, check Cilium's replacement status and Service
  entries as well as end-to-end traffic. Successful requests alone do not
  prove Cilium handled them while old kube-proxy rules may still exist.
- Verify the direct API endpoint is reachable and trusted from each node,
  Cilium's Kubernetes version compatibility, existing Service/DNS/NodePort
  behavior and a maintenance window. The HAProxy VM remains a single point
  of failure. Existing Service connections may break during the change.
- Prepare and test worker-1 rollback, including its certmgr restart.
  Prepare and test a persistent NixOS per-node kube-proxy disable and rollback
  for the other workers and control planes, without touching kubelet or PKI
  safeguards. A manual stop alone is not persistent across rebuilds or boots.
- Cilium's direct `k8sServiceHost` and `k8sServicePort` have been applied and
  all agents reported healthy. Continue to verify direct API access and trust
  from every node and Service connectivity before proceeding.
- Verify Flux prunes the temporary replacement override after the change is
  applied, and validate remaining nodes after their agents restart without it.
  Validate DNS, IPv4 and IPv6 Service traffic, the existing NodePort path and
  BGP. Stop on failure and use a validated rollback.
- Test restoration of kube-proxy and Cilium's previous mode before relying on
  rollback; transitions can break established connections. Do not claim the
  requirement is complete until kube-proxy is persistently disabled and
  Cilium replacement and Service traffic are verified on all five nodes.

The baseline below predates the 2026-12-14 Cilium cutover. Calico was removed;
basic cross-node dual-stack pod connectivity and IPv4 API access passed after
changing reverse-path filtering to loose mode. Flux resumed and all nodes were
Ready, but periodic API-server restarts remain unresolved. Do not treat the
historical network or Flux observations below as the current state.

The repository targets NixOS 26.11 and Kubernetes 1.37.2. On 2026-12-16,
`kubectl get nodes` reported Kubernetes 1.37.2 for all active nodes; this did
not verify their NixOS versions. Cilium 1.20 lists Kubernetes 1.33 through 1.36
as tested, not 1.37; validate compatibility. The live etcd
cluster now runs 3.7.4. A NixOS generation rollback alone may not restore
etcd data; backup and restore validation remain outstanding.

On 2026-12-15, live etcd membership was migrated to three started voters:
control-1 (`d579d2a9b6a65847`), control-2 (`ec0a8f144986116`), and control-3
(`c10f11d754ee5b34`). The learner promotion completed; local status checks on
all three nodes reported `IS LEARNER=false` and no endpoint errors. Control-1
reported etcd healthy, `kube-controller-manager` active, and API `/readyz`
returned `ok`. A controller-manager restart failure was reported during an
earlier control-1 rebuild; it recovered and was active at the latest check.
The etcd service was restarted on control-2 and control-3 individually; both
rejoined. A controlled control-2 outage test then stopped its etcd service
while control-1 and control-3 remained up. The leader committed a proposal,
the controller manager stayed active, and API `/readyz` returned `ok`.
Control-2 restarted and caught up. It logged transient `too many requests`
warnings during an earlier startup before becoming ready. Unplanned host-loss
behavior remains untested. The API client endpoint was switched to HAProxy on
the active nodes and was previously checked with admin kubeconfigs; API
`/readyz` and all node statuses passed afterward. On 2026-12-16, the default
`sudo kubectl` context on control-1 was observed pointing directly to
control-1; the HAProxy endpoint was verified using an explicit override.
Control-1's peer listener was restored
and persisted. Its controller manager lost leadership during the etcd restart
when API lease renewal timed out, then recovered. API `/readyz` returned `ok`,
all three Kubernetes nodes were Ready, and all three etcd voters were started.
The staged certmgr-action correction was tested and switched on control-2 and
control-3, each with a successful local etcd health check.

## Historical baseline: 2026-12-11

- Three NixOS 26.05 nodes run Kubernetes 1.36.3: one control-plane and two
  schedulable workers. All three were `Ready` on 2026-12-11.
- Calico 3.33.1 dual-stack is active. Its CNI binaries and config use
  `/var/lib/cni/bin` and `/var/lib/cni/net.d`, avoiding NixOS kubelet cleanup
  paths.
- Calico node, Typha, and kube-controller pods were Ready after both node
  rebuilds. IPv4 and IPv6 pod and Service connectivity had passed earlier
  smoke tests; repeat those tests as part of future change validation.
- CoreDNS was bootstrapped before Flux could resolve the Git host, then
  reconciled from Git. Both CoreDNS pods and the `kube-dns` Service were Ready.
- Following the service-account signing-key recovery on 2026-12-09, both nodes
  were `Ready`; all Calico pods and all four Flux controllers were `1/1`.
  Flux's `apps`, `calico-crds`, `infrastructure`, and root Kustomizations and
  both GitRepositories were Ready. The cluster source was at
  `feat/calico-dual-stack@sha1:76811d58a9c167d09947979c47c7872ee8bfdfd8`;
  the application source was at
  `main@sha1:7268c639a4739c01d45df933ac424eef535adebe`.
- CloudStack CCM and CSI are not configured; they are not required for
  Kubernetes or Cilium.
- `k8s-worker-2` was provisioned and joined on 2026-12-11.

## Remaining work

### 1. Backups and restore

**Status:** CloudStack VM snapshots were selected, but no schedule, retention
policy, off-site copy, or restore drill is configured.

Define backup coverage for etcd/Kubernetes state and application persistent
data, with retention, encryption, failure-domain separation, RPO/RTO, and
documented restore steps. VM snapshots alone may not provide a consistent,
independent backup of etcd and volumes. If CloudStack CSI is enabled, configure
and test its snapshot controller, CRDs, and VolumeSnapshotClass separately.

**Benefit:** limits data loss and gives a measured recovery path.
**Tradeoff:** consumes storage and requires recurring restore tests and
operational ownership.

### 2. Availability and capacity

**Status:** all three control planes are registered, with two workers. HAProxy
has all three API backends and the in-cluster API Service lists all three.
API-server
restarts remain unresolved. Etcd has three started voters. Controlled
restarts and rejoin were verified on each secondary, and a controlled
single-member outage/recovery test on control-2 passed. Unplanned host-loss
behavior remains untested.

Investigate the recurring API-server restarts and earlier API Service
connection refusals before relying on the cluster for failure experiments.
Check workload placement, requests, disruption budgets and remaining worker
capacity so that applications can actually recover after a worker loss.

The active `apiserverAddress` in `cluster-vars.nix` points to HAProxy at
`10.1.1.248`. All active node configurations use that endpoint. The default
`sudo kubectl` context on control-1 was observed pointing directly to
control-1 on 2026-12-16; other admin contexts were not checked at that time.
`masterAddress` remains control-1 because the NixOS
Kubernetes module uses it for etcd endpoints. The NixOS definitions bind each
control-plane API server to its host address, and kubelet firewall rules are
derived from all declared control-plane hosts. The control-plane configuration
opts out of `easyCerts` and the staged shared-CA PKI is deployed. This is not
an HA deployment:
no redundant API VIP or DNS name is configured, and control-plane 2 and 3 are
provisioned, with address metadata staged in
`plannedControlPlanes` and hardware files under `hosts/k8s-control-2/` and
`hosts/k8s-control-3/`. Both secondaries are registered. On 2026-12-16, the
single HAProxy VM at `10.1.1.248` was configured with all three API backends
and reloaded successfully. Earlier probes through HAProxy returned `/readyz`
`ok`; API failover after enabling the new backends has not been tested. The
proxy VM remains a failure point.

The api-active targets are active on control-2 and control-3, and the
live cluster now has three etcd voters. Control-1 has a restricted peer
listener. The sequential learner and promotion sequence passed both the
isolated etcd 3.7.4 test and the live membership migration. Controlled etcd
restarts on control-2 and control-3 both rejoined successfully. A controlled
control-2 outage also left the leader and API healthy; control-2 restarted and
caught up. Unplanned host-loss behavior remains untested. Validate certificate
renewal and API failover, including in-cluster access, and
document control-plane recovery. The current HAProxy remains a single point
of failure.

**Benefit:** reduces downtime from node failures.
**Tradeoff:** requires more CloudStack resources and careful sequencing;
control-plane HA also requires a PKI and API-endpoint redesign.

### 3. PKI and certificate lifecycle

**Status:** the control-plane configuration opts out of NixOS Kubernetes
`easyCerts` and uses explicit certmgr specs for a shared-CA design. The
existing active CA and control-1 CFSSL issuer are reused; the root CA is not
rotated. Each planned control plane requests node-specific API/etcd
certificates, uses the same service-account signing key, and connects to its
own local etcd client endpoint. Flake checks assert these properties. The
deployed api-active configurations do not yet provide tested API failover;
their normal-name replacements built to the same system paths on Linux.

A targeted change in
`modules/easy-certs-fix.nix` removes Kubernetes `system:` identity CNs from
certmgr's requested SANs while retaining those CNs as certificate identities.
It remains applicable to the worker configurations, which still use
`easyCerts`. Live certificate renewal still needs validation.

The unused alternative private-CA configuration was removed. Its public
certificates and encrypted issuer-key backup are retained.

Control-1 uses a stable service-account signing key. Control-2 and control-3
run staged controller configurations with pinned trust in the active CA and
have obtained kubelet client certificates from the live issuer. Their
CFSSL token and signing key were copied securely. Etcd is active on both
secondaries; their default configurations would disable etcd and Kubernetes
systemd services. Live certificate renewal has not yet been observed. The
deployed staged configurations allow renewal to restart etcd, the API server,
controller manager, or scheduler for their certificates but suppress restarts
of inactive Kubernetes services. Both API serving certificates verified
against the pinned CA for their node IPv4 addresses and HAProxy; both
API-server etcd client certificates authenticated to local etcd as the
`kubernetes` user. The checked API serving certificates expire on 2027-01-14.

The api-active targets are active on control-2 and control-3. Both retain etcd
member settings, use lease-based API endpoint reconciliation and leave the issuer
disabled. Both run their kubelet and proxy. Direct TLS-verified `/readyz` checks passed
for all three API servers. Both secondary controller and scheduler identities
could read their leases through their local API. Controlled stops of the
control-1 controller manager and scheduler caused control-2 to acquire and
renew the respective leases; the control-1 services were restarted. Control-3
takeover remains untested. HAProxy is now configured for all three APIs.

After the earlier firewall rollout, both secondary APIs reached the then three registered
kubelets through the node proxy. The primary API reached both workers, but its
own node-proxy request returned `address not allowed`: its hostname resolves
to a loopback address, and the API server defaults to hostname-first selection.
All three registered kubelet serving certificates failed IP-address
verification, so switching to InternalIP first would break TLS verification.
Hostname verification succeeded for control-1's kubelet. The repository
removes the control-1 hostname's automatic loopback mapping while retaining
its configured node-IP mapping. This system-wide resolver change was built,
tested, and switched on control-1; `etcd.local` still resolved to loopback,
all five services remained active, and the primary API reached all three
kubelets. After control-2 joined, control-1's proxy request for its kubelet
failed because the hostname did not resolve. The host mappings were deployed
on control-1 and its control-2 kubelet proxy health check then passed; the
mappings were then deployed on both secondaries. Direct checks through each
API server successfully reached all three control-plane kubelets.

Before adding either secondary API to normal traffic, validate live certificate
renewal and the remaining control-plane recovery procedures. The current issuer
remains control-1, so new issuance and renewal depend on that node being
available. Design certificate-expiry monitoring and issuer recovery before
production use.
`sops-nix` is configured for host secrets, with age identities and private
keys kept outside Git. `.sops.yaml` currently trusts the
new per-host identities, with encrypted backups in the operator's password
manager. The worker's pre-existing identity has unknown provenance and is
preserved but not trusted or used. Keep the root signing key offline. This shared-CA design is a staged lab solution, not a production PKI
certification; define expiry monitoring, issuer recovery, and a tested
rotation process before production use.

**Benefit:** explicit trust boundaries and controllable renewal.
**Tradeoff:** certificate mistakes can interrupt API access; test issuance and
rotation before replacing the current setup.

### 4. Network exposure and firewall allowlists

**Status:** source-specific NixOS host rules are configured in
`modules/firewall.nix` for the three current nodes. API `6443` and CFSSL `8888`
are restricted to node IPv4 addresses; kubelet `10250` is restricted to the
control-plane node addresses; Cilium VXLAN `8473` and health TCP `4240` are
restricted to current node addresses for both families. MobaXterm SSH is
unchanged. Basic Cilium connectivity has passed, but broader tests remain. No VPN or direct
administrator API source is configured, so direct remote `kubectl` must wait
until an admin/VPN range is chosen. A stable private API DNS name is also not
configured. Metrics
Server traffic is not included in the kubelet allowlist; add its verified
source path on TCP `10250` when deploying it.

Source-specific allow rules for the planned control-plane addresses on API,
kubelet, and Cilium ports were built, rolled out, and checked on all five
nodes. Both secondary APIs reached each registered kubelet via its node proxy.
Cilium agents run on both newly registered control planes, but comprehensive
cross-node connectivity remains untested. The normal host targets built to
the same system paths as the deployed configurations on 2026-12-16.

The FRR stage was tested and switched on the API load-balancer VM on
2026-12-16. It was later updated with peers for all five nodes. FRR and
HAProxy remained active, the API was ready through HAProxy, and all registered
nodes were Ready. TCP 179 was previously reachable from control-1 over both
IP families. After enabling Cilium BGP and applying the peer configuration,
all ten sessions were established with zero accepted or sent prefixes. The
stage denies all BGP routes and prevents bgpd from installing kernel routes;
the BGP tables and kernel BGP routes were empty. Filtering with actual route
advertisements, approved VIP ranges, CloudStack
forwarding, ECMP, and external connectivity remain untested; co-locating FRR
with HAProxy also shares their failure domain.

Reverse-path filtering is configured in loose mode to accommodate asymmetric
Cilium overlay routes. This retains source reachability validation but is less
strict than requiring the return route to use the packet's ingress interface.

CloudStack review found an all-source TCP `6443` firewall rule on the public
Source NAT IP. The operator reports another service uses it, so do not remove
it until its owner and traffic path are identified. No matching port-forward
appears in the provided list; check other CloudStack forwarding/load-balancing
configuration and restrict the rule to its required source when known. Public
SSH forwards on ports `1222` and `1223` target the control-plane and worker
from `0.0.0.0/0`; these are being retained temporarily, but should be
restricted to an admin/VPN source before production. Public TCP `80`/`443`
forward to NPM as intended. The current NPM upstream is HTTP over the private
network to worker `10.1.1.71:31644`, so no public NodePort forward is needed;
the reported NPM IPv4 source is `10.1.1.3`. Keep the Kubernetes API private.
Configure a stable private API DNS alias when VPN access is designed, then
include it in the replacement API certificate.

**Benefit:** narrows reachable control-plane and node services.
**Tradeoff:** an incorrect allowlist can lock out administration or break
cluster networking; validate rules from each required source before enforcing.

### 5. Workload and host-endpoint policy

**Status:** Cilium uses default policy enforcement and its pod interfaces are
trusted by the host firewall. Existing policies and host protection require
review and validation.

Inventory application traffic and dependencies, then introduce default-deny
and explicit allow policies in stages. Include DNS, ingress, monitoring,
control-plane, and required egress. Define and test host-endpoint policy before
removing the trusted-interface exception.

**Benefit:** reduces lateral movement and limits accidental exposure.
**Tradeoff:** incomplete rules can break DNS, app dependencies, health checks,
or node/control-plane traffic. Apply incrementally with recovery access.

### 6. Secrets and credential rotation

**Status:** the Flux Git credential is provisioned out-of-band. The
`sops-nix` NixOS module, host key paths, and host-specific age encryption rules
are configured, and the new host identities have encrypted password-manager
backups. The worker's pre-existing key remains untouched and unused because
its provenance is unknown. An inactive encrypted issuer-key backup remains in
the repository; Flux SOPS decryption is not configured.

Add encrypted NixOS host secrets and configure Flux decryption for
age-encrypted Kubernetes secrets. Test key recovery, document deploy-token
rotation and revocation, and never commit plaintext secrets or age private
keys.

**Benefit:** repeatable, auditable secret delivery without plaintext Git
secrets.
**Tradeoff:** key loss or incorrect decryption configuration can block
deployments; securely back up recovery material and test rotation.

### 7. Monitoring and incident response

**Status:** Prometheus/Grafana are selected but not deployed. Discord is the
selected notification destination, but no webhook is configured. No external
uptime monitor is selected.

Define node, control-plane, etcd, CNI, storage, ingress, certificate-expiry,
and workload alerts. Route critical alerts outside the cluster and document
who responds and how to recover if the cluster is unavailable.

**Benefit:** improves detection and diagnosis.
**Tradeoff:** consumes resources and needs maintenance; in-cluster-only alerts
cannot report a total cluster outage.

### 8. CloudStack and dual-stack validation

**Status:** cross-node IPv4 and IPv6 pod ping and IPv4 API access passed after
the Cilium cutover. Provider routing, firewalls, and MTU need further validation.

Verify IPv4/IPv6 forwarding, node routes, VXLAN UDP `8473`, health TCP `4240`,
MTU/fragmentation behavior, and ingress reachability across nodes and from the
NPM network. Retest after provider or CNI changes.

**Benefit:** catches provider-specific failures before important workloads
depend on the cluster.
**Tradeoff:** requires access to CloudStack/network configuration and testing
from representative paths.

### 9. External edge, storage, and application recovery

**Status:** Nginx Proxy Manager is external to this repository and is a
potential single point of failure. CloudStack CCM/CSI are not configured. The
application storage and recovery requirements have not been fully inventoried.

Confirm NPM upstreams, TLS, allowed sources, and recovery/backup. Inventory
application PVC and data requirements before enabling CSI or selecting another
storage path. Document application restore and dependency ordering.

**Benefit:** makes the complete user-facing and data path recoverable.
**Tradeoff:** provider-managed load balancing or storage adds cost and
provider-specific behavior; validate before enabling.

### 10. Headlamp access model

**Status:** deployed by Flux at revision `e435783` using chart `0.46.0`. The
Helm values use the built-in read-only `view` ClusterRole and disable Helm
operations and shared service-account authentication. A temporary Ingress for
`headlamp.iswleuven.be` is active. The operator reports that NPM has an Access
List and HTTPS, DNS points to NPM, and TCP NodePort `31644` is restricted to
NPM's private IP `10.1.1.3`.

The current UI login uses the Headlamp service account's short-lived,
read-only token. Metrics Server is not installed, so the `metrics.k8s.io` API
and CPU/memory metrics in Headlamp are unavailable. On 2026-12-09, both
kubelet serving certificates were verified against the cluster CA, with DNS
SANs matching their node names. This confirms the current kubelet TLS chain
works, but does not replace the planned managed PKI before production. When
adding Metrics Server later, provide it the public cluster CA certificate,
prefer node `Hostname` addresses, and keep kubelet TLS verification enabled.
Headlamp will also need explicit read-only `get`/`list` access to the metrics
API. For multiple users or administrative actions, use per-user Kubernetes
credentials or OIDC so the API server enforces each user's RBAC. NPM proxies
HTTP to worker `10.1.1.71:31644`, with its Access List enabled and TLS
terminated at NPM. Do not rely on a Kubernetes token as a perimeter control or
publish an unauthenticated administrative UI. To turn off the temporary route,
remove the NPM proxy host and `apps/headlamp-ingress.yaml`, then push; Flux
pruning removes the Ingress.

**Benefit:** convenient cluster inspection and operations.
**Tradeoff:** a reachable dashboard expands the attack surface; service-account
permissions and ingress/authentication must be designed before exposing it.

## Suggested order for production hardening

1. Replace the temporary Headlamp service-account login with per-user identity
   before expanding access to other users or granting write privileges.
2. Before deploying Metrics Server, configure it to trust the cluster CA and
   use node hostnames; add scoped metrics RBAC for Headlamp if metrics are
   needed.
3. Define backup coverage and test a restore.
4. Inventory application/storage and network dependencies.
5. Add monitoring and external alerting.
6. Apply network and firewall restrictions incrementally.
7. Test unplanned etcd member/host failure recovery, validate the staged PKI
   on the live control plane, and design API endpoint redundancy before
   enabling additional Kubernetes control-plane services.
8. Re-run dual-stack, restore, and failure-mode tests before production use.
