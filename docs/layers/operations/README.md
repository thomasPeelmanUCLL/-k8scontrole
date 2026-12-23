# Operations and evidence

## What this layer does

Monitoring, tests, recovery procedures and measurements show whether the
platform actually works. A configuration that builds is not by itself proof
that routes, applications or failover work.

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
during collection and later fell. Other machines have not yet been cleaned.

The repository configures daily Nix garbage collection for the six named
machines. On 2026-12-23, worker-2's timer was enabled, and a manual service
run succeeded, retaining generations 13-15. Worker-1's timer was enabled,
but its first manual cleanup refused to run because generation 22 was booted
while generation 29 was current. After deploying the revised guard, a manual
run succeeded, retaining generations 22 and 28-30 and freeing 2.1 GiB.
Control-1's timer was enabled, but its manual run refused cleanup because
its booted system did not match any remaining system generation. Nix's root
query listed `/run/booted-system` as a root; the deployed guard still requires
a matching generation. A subsequent repository change accepts that runtime
root only when Nix confirms it directly; this change is not yet deployed.
Deployment on the other three machines and an automatic timer-triggered run
remain unverified.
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
