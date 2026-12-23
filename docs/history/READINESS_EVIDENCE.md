# Historical readiness evidence

These observations are historical and do not establish the current cluster state.
See the [current worklist](../../PRODUCTION_READINESS.md).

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

## Cluster context after the Cilium cutover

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
