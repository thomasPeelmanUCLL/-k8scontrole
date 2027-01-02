# Operations and evidence

## What this layer does

Monitoring, tests, recovery procedures and measurements show whether the
platform actually works. A configuration that builds is not by itself proof
that routes, applications or failover work.

## Read-only platform smoke checks

The opt-in [smoke tool](../../../tests/platform-smoke/smoke.py) checks the
normal healthy state without changing cluster resources. It needs Python 3 on
each machine, plus `kubectl` access on control-1 and `vtysh` and `ip` on the
load balancer. Run it from a checkout of the intended revision:

```bash
# On control-1, with permission to read resources and exec Cilium status:
sudo python3 tests/platform-smoke/smoke.py cluster

# On the load balancer, with permission to query FRR:
sudo python3 tests/platform-smoke/smoke.py router
```

From an external IPv6-capable Windows client with Python 3 and the repository
checkout, run:

```powershell
python .\tests\platform-smoke\smoke.py external
```

The checks require all five expected nodes and Cilium agents, IPv4 BGP peers
and Gateway next hops; they also check Gateway and route status, production
Issuer and Certificate readiness, and external HTTPS with certificate
verification. A missing command, permission, unhealthy component or failed
request is a failure, not a skipped success. Run all three modes; passing
only one is not an end-to-end pass. The external check uses the public DNS
name and IPv6, not an internal address or a proxy.

These are point-in-time checks. They do not prove IPv6 BGP session health,
external TCP/UDP forwarding, certificate renewal, tenant isolation or
node-failure recovery. The demo routes are not required. Failure experiments
and changes to live resources require separate approval.

## Kyverno audit preparation

The repository prepares [Kyverno](../../../platform/kyverno/) for Flux, but
its installation and policies have not yet been verified on the live cluster.
Publishing [its Flux reconcilers](../../../clusters/flux/kyverno.yaml) will
install Kyverno and enable the audit policies; it is not a passive documentation
change. Review the live cluster, capacity and rollback before publishing.

The configuration pins chart `3.10.0` (Kyverno `1.20.0`), with two admission
replicas required to run on different workers. Verify sufficient capacity,
placement and webhook connectivity before relying on this for availability.
The controller reconciler has pruning disabled; deleting that reconciler does
not uninstall Kyverno. The policy reconciler has pruning enabled, so removing
its policies from Git can remove those checks after reconciliation.
Kyverno's default registry mutation is disabled. During audit, its resource
webhooks are configured to fail open on errors, and the nine policies use
`Audit`, not `Deny`. Enforcing policy and choosing fail-open versus fail-closed
behavior require a separate decision and tested recovery procedure.

Eight policies carry forward the pod checks from the prototype below. A ninth
audits whether Namespace objects have the `restricted` enforcement label
pinned to `v1.37`. That label check neither configures Pod Security Admission
nor detects API-server exemptions or defaults. Restricted Pod Security is not
yet enabled by this configuration. Kyverno's own namespace remains excluded
from its admission webhook to avoid a self-dependency; this is a policy
coverage gap, not an exemption from Pod Security Admission. The configured
webhook includes `kube-system`, while the chart enables background scanning
without resource filters; verify both behaviors live rather than assuming
complete coverage.

The [Kyverno check](../../../tests/checks/kyverno.nix) renders the pinned
chart and uses its matching CLI to test passing and failing examples for all
nine policies. It also tests that a sample exception skips only its named
policy and matching pod. These checks do not prove live admission, report
freshness, rollout safety or actual workload compliance.

Before deploying, inventory existing Kyverno resources and webhooks, namespace
labels, privileged system workloads, API-server Pod Security exemptions,
worker resources and any broader RBAC grants. After a separately approved
deployment, check the Flux reconciler, HelmRelease, admission replicas and
endpoints, then verify reports for known passing and failing workloads,
including system namespaces. Preserve both report kinds locally, for example:

```bash
kubectl get policyreports.wgpolicyk8s.io -A -o yaml > policyreports.yaml
kubectl get clusterpolicyreports.wgpolicyk8s.io -o yaml > clusterpolicyreports.yaml
```

Record the UTC capture time, policy revision, scan freshness, namespaces
covered, failures, skips and errors. Reports describe observed resources,
not every future pod or denied request; missing or stale reports are not a
pass. Treat them as potentially sensitive inventory. Resolve violations or
approve documented exceptions before any enforcement rollout.

Policy exceptions are enabled only in the platform-owned `kyverno` namespace.
Before using them, verify that only authorized platform operators can create,
update or delete them, including through cluster-wide RBAC. Each reviewed
exception must identify the exact policy and workload, owner, reason,
compensating controls and expiry. Add approved `PolicyException` resources in
`platform/kyverno/policies/` and its Kustomization, test their scope with the
Kyverno CLI, and review the resulting report. Labels alone are not a safe
workload identity if untrusted users can create pods with those labels. Review
exceptions periodically and remove them after expiry; expiry is a manual
process, not automatically enforced. A Kyverno exception cannot override Pod
Security Admission. Namespace-level Pod Security exceptions require separate
review and compensating controls and mean that namespace is not fully
Restricted.

## Pod policy audit prototype

The opt-in [pod policy prototype](../../../platform/policy-audit/) is not
included in Flux and has not been installed or validated against the live
API server. It uses Kubernetes `ValidatingAdmissionPolicy` with `Warn` and
`Audit`, not `Deny`. It evaluates eight checks: explicit image tags or digests,
no `latest` tag, no privileged containers, no privilege escalation,
`runAsNonRoot: true`, a restricted seccomp profile, CPU and memory requests,
and application readiness probes. Security and image checks include init and
ephemeral containers; resource requests apply to application and init
containers, and readiness probes to application containers only.

The [flake check](../../../tests/checks/policy-audit.nix) renders the policy
and exercises each CEL rule with passing and failing examples. It runs under
the repository's `nix flake check` CI command. This is a local CEL interpreter
test, not proof of API-server type checking or actual admission behavior.

If installed later, the binding covers pod creates, updates and ephemeral
container updates in every namespace; it does not retroactively inspect
existing pods. Warnings are returned to the admission client, which may be a
controller rather than a person. Audit annotations require a suitably
configured and accessible Kubernetes API audit log; that configuration has
not been established here. Neither mechanism alone is a report of all
existing workloads. Validate audit capture and inventory existing workloads
before drawing conclusions.

This prototype does not enforce the restricted Pod Security Standard or
provide an exception process. Before enforcement, inventory first- and
third-party workloads, review each violation, pin the desired Pod Security
version, document and narrowly scope exceptions with owners and expiry, and
test pass/fail behavior and recovery in an isolated environment. Namespace
exemptions from Pod Security Admission remove its checks for that namespace;
they are not per-rule exceptions and need compensating controls. Decide how
to authorize, audit and expire per-rule exceptions before adding any. Native
admission runs in the API server rather than a separate policy controller;
design its failure and lockout experiment accordingly and obtain separate
approval before live changes.

## Radar dashboard

The repository prepares Radar 1.25.1 as a Flux-managed, cluster-wide
dashboard for Flux and cert-manager. It is a separate web UI, not a Headlamp
plugin. The planned access is a Headlamp Desktop port-forward to
`radar/radar` on port `9280`; no Ingress or Gateway route is configured.
The [release](../../../platform/radar/release/radar.yaml) disables writes,
exec, Helm changes, MCP, Cloud and Secret collection. Certificate status
comes from cert-manager resources; certificates found only in Secrets are
not collected. Radar's ClusterRole also permits a self-subject access review.
The existing Headlamp permissions are unchanged.

The [infrastructure](../../../platform/radar/infrastructure/radar.yaml)
places an ingress-deny NetworkPolicy and a Cilium egress policy before the
release is reconciled. The egress rule permits only the Kubernetes API
entity; it does not permit DNS or Prometheus, so Prometheus-backed charts
and other network integrations are not expected to work. Version checks and
usage reporting are also disabled. The pinned chart archive is rendered and
its permissions checked by [a flake check](../../../tests/checks/radar.nix);
the OCI chart and the tested archive matched locally, but the live artifact
and image have not been independently verified.

Radar has no sign-in in this configuration. ClusterIP alone is not isolation,
NetworkPolicies are additive, and node-originated traffic may bypass ingress
policy. Anyone who can reach Radar can see the data its ServiceAccount can
read, including ConfigMaps. Before treating it as private, check effective
RBAC and all applicable policies, test access from another pod and from
nodes, and verify that Headlamp port-forward and API connectivity work.
Do not expose it through an Ingress or Gateway without a separately reviewed
authentication and network design.

This is configured but **not yet deployed or live-verified**. Review and
approve deployment separately; after deployment, check Flux, Radar readiness,
both dashboard views, and permitted and blocked traffic. Certificate renewal
and ongoing metrics collection are not established by a working UI.

## Current setup

FRR and HAProxy were verified active after the router stage was switched. The
API was ready through HAProxy. All five nodes, including the newly registered
control-2 and control-3, were Ready at the latest node check.
All ten BGP sessions are established, with no BGP routes shown. Prometheus and
Grafana are not deployed; certificate renewal, restore and broader failure
behavior remain unverified.

The Gateway demo's flake check tests rendered RBAC and a mock authorization
checker. The optional live checker and its impersonation requirements are
documented in the [Gateway layer](../application-edge/README.md); neither
check proves that traffic flows.

On 2026-12-23, the Cilium 1.20.6 preflight was stopped at 4/5 ready nodes.
Worker-2 was still pulling the image and showed 86-90% CPU I/O wait over
four samples. Its kernel log contained ATA write timeouts at around 01:06 and
journald watchdog failures around 15:31-15:35; their relationship to the
current stall was not established. The operator reported network-attached
storage. An API request timed out and a load-balanced readiness check reported
an etcd failure; three later readiness checks against each API server passed.
The operator deleted the temporary preflight resources, but the worker-2
preflight pod was still terminating afterward. Cilium remained at 1.20.5,
with its agents and operator ready. Investigate storage and the intermittent
API failure before retrying.

After cleanup, the 1.20.6 preflight was repeated: all five DaemonSet pods
and the validation Deployment became Ready. Its resources were deleted; a
worker-2 pod initially remained terminating but subsequently disappeared.
During the preflight, a Cilium operator lost its leader-election lease after
an API request timed out. Five subsequent readiness requests to each direct
API endpoint and the load-balanced endpoint succeeded. The timeout's cause
remains unverified; these samples do not establish long-term stability.
The 1.20.6 HelmRelease change was then pushed and Flux started the live
upgrade. During the rollout both new operators restarted after lease
timeouts. Helm recorded the upgrade as failed when the agent rollout exceeded
its five-minute timeout, but the DaemonSet subsequently reached 5/5 Ready
and Envoy 5/5 Ready. The HelmRelease remained failed; the API and a local
Gateway HTTP check passed. Full networking and release recovery are unverified.

At 23:18 UTC, a Cilium agent reported an API readiness failure involving etcd.
At 23:22, all three direct APIs and the load-balanced endpoint passed
readiness checks and all nodes reported Ready. Subsequent etcd logs showed
slow reads on all three controls and a 13.47-second disk sync on control-2
at 23:28, alongside leader-change errors. I/O pressure was high while the
Nix cleanup service was inactive on the controls. Control-2 had free disk
space and inodes, with no matching kernel storage errors in the checked
window. All 44 direct and load-balanced API readiness samples passed from
23:35 to 23:40, but etcd logs showed another leader loss at 23:41 and slow
disk syncs on control-2 and control-3. The cause of the intermittent
instability remains unknown. Do not treat the passing samples as proof of
sustained health; at that point, HelmRelease recovery and the pre-release
upgrade remained unverified.

After the operator chose to proceed toward 1.21.0-pre.5 despite these risks,
the required preflight reached 5/5 DaemonSet pods and a 1/1 validation
Deployment. BTF was readable on all five nodes. The temporary preflight
resources were deleted and their pods subsequently disappeared. The preflight
does not establish that the upgrade or rollback will work. On 2026-12-24,
control-1's timer-triggered cleanup started at 00:08 UTC and completed
successfully; the other timer-triggered runs remain unverified.

Flux then upgraded Cilium to `1.21.0-pre.5`: Helm revision 11 reported
success, all five agents reported Ready with the pre-release image and
`cilium-dbg status --brief` returned OK on each. Envoy was 5/5, operators
2/2, and the existing Gateway HTTP route returned 200. A demo pod resolved
the Kubernetes Service through CoreDNS. These checks do not prove complete
network or tenant isolation behavior. An agent reported another API etcd
readiness failure during the rollout. Flux's infrastructure Kustomization
timed out its ten-minute health check before the longer Helm action
completed. At 00:40 UTC, infrastructure, platform-gateway and apps all
reported Ready on revision `98dbb6f`, and the HelmRelease remained Ready.
An HTTPRoute label-removal test on the pre-release returned HTTP 404 by the
10-second sample without a route annotation and remained rejected through
90 seconds; the existing Gateway HTTP control returned 200 throughout, and
the temporary namespace was no longer present at the subsequent check.
Control-1's etcd log recorded another leader loss at 00:38 and slow disk
syncs at 00:39; the underlying instability remains unresolved.

During that investigation, both CoreDNS pods and all four Flux controller
pods were observed on worker-2; the Flux pods reported not Ready. Worker-2's
checkout was updated from `5d54cce` to the cluster's applied `bfe15fb`
revision, but a dry activation remained stuck while evaluating the system
configuration. No system switch was reported.

Worker-2 was then cordoned and CoreDNS temporarily scaled to three replicas.
Its two original CoreDNS pods were deleted one at a time; their endpoints
became not Ready, and three replacement pods reported Ready on worker-1.
Before the deletions, a direct IPv4 DNS query to the first worker-1 pod
returned the Kubernetes Service address. This is not a DNS failover test:
all three Ready replicas were on the same node.
Ingress NGINX was also temporarily scaled to two replicas and its worker-2
pod deleted. Two controller pods on worker-1 reported Ready and the worker-2
endpoint became not Ready. A direct HTTP request through the first worker-1
controller returned 200 before the deletion. Headlamp's single backend
remained on worker-2, so controller relocation alone does not preserve it.
After a worker-2 reboot, the node was Ready but still cordoned, its Cilium
agent was Ready, and kubelet, containerd and journald were active. The kernel
version remained 6.18.67. I/O pressure decreased substantially on a later
sample, all four Flux deployments reported Ready, CoreDNS reported 2/2, and
an IPv4 DNS Service query returned the Kubernetes Service address. Long-term
storage stability remains unverified.

The worker-2 dry activation then completed, reporting only a firewall reload.
After the requested switch, `/run/current-system` pointed to the dry
activation's target and kubelet and containerd were active. Both configured
proxy-mark firewall rules were present, and an IPv4 Gateway NodePort request
from worker-2 returned HTTP 200. This does not verify other traffic. The node
reported Cilium OK and both BGP peers established, and was then uncordoned.
Generations 1-11 were deleted, retaining 12-14; GRUB was refreshed and Nix
garbage collection reported 3.0 GiB freed. I/O pressure rose substantially
during collection and later fell. At that point, the other machines had not
yet been cleaned.

The repository configures daily Nix garbage collection for the six named
machines. On 2026-12-23, worker-2's timer was enabled, and a manual service
run succeeded, retaining generations 13-15. Worker-1's timer was enabled,
but its first manual cleanup refused to run because generation 22 was booted
while generation 29 was current. After deploying the revised guard, a manual
run succeeded, retaining generations 22 and 28-30 and freeing 2.1 GiB.
Control-1's timer was enabled, but its manual run refused cleanup because
its booted system did not match any remaining system generation. Nix's root
query listed `/run/booted-system` as a root. After deploying a guard that
verifies that root directly, a manual run succeeded, retaining generations
37-39 and freeing 1.5 GiB; the booted system remained a root.
Control-2's timer was enabled and a manual run started, but it encountered
long I/O waits and an SSH disconnect. It finished after 26 minutes, freeing
1.4 GiB and retaining the booted generation 1 and generations 12-14.
Control-3's manual run succeeded, freeing 1.2 GiB and retaining the booted
generation 1 and generations 12-14. The staged load-balancer target was
switched and its manual cleanup succeeded, freeing 2.0 GiB and retaining the
booted generation 1 and generations 5-7. Worker-1 and worker-2 were then
switched to the latest runtime-root guard. All six timers were observed
active; control-1's later timer-triggered run is noted above. The final
worker switches created new generations after their manual cleanups.
The timers are staggered hourly from 00:00 through 05:00 local time, with up
to ten minutes of random delay; missed runs are not caught up. Staggering and
idle I/O priority do not guarantee that collection will not overlap or affect
the shared storage. Before collection, the service retains the current system
generation and two previous ones, as well as newer generations. It also
retains a generation matching the booted system, if present. If none matches,
it verifies that Nix recognizes `/run/booted-system` as a root and refuses
cleanup if that check fails. A runtime root protects the store path but does
not restore a missing boot-menu generation. It refreshes the boot menu after
pruning and retries a failed boot-menu refresh before later collection.
It does not delete generations of other profiles. Avoid system switches during
the maintenance window; scheduled cleanup has not been tested concurrently
with NixOS activation.

## Required evidence

- Verify routes on FRR and service access from outside Kubernetes.
- For the planned OPNsense network, test management access, WAN/LAN routing,
  NAT, firewall rules, return traffic and rollback before migrating workloads.
- Run a continuous load test during Ingress-to-Gateway migration.
- Power off a node receiving traffic; measure route withdrawal and failed
  requests, tune the configuration, and measure again.
- Keep reproducible scripts and record decisions, results, issues and AI use.

See [target architecture](../../TARGET_ARCHITECTURE.md) and the
[readiness worklist](../../../PRODUCTION_READINESS.md).
