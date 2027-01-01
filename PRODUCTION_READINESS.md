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
  prefixes and no BGP kernel routes. The baseline policy denies all BGP routes
  and starts bgpd with `-n`, but a later temporary test unexpectedly installed
  a BGP kernel route despite that flag. Its cause is unverified. Flux applied
  the Cilium BGP setting and the operator registered its BGP CRDs after a restart.
  Worker-2's restarted Cilium agent
  initially waited for those CRDs, then recovered. All five agents report
  healthy with BGP controllers started. Flux applied an advertisement for
  the shared Gateway. The Gateway routing configuration is active and
  persistent; five kernel next hops were observed and an HTTP request from
  the router to the Gateway IP returned 200. A Windows client received HTTP
  200 through the public IPv4 test port; its CloudStack forwarding rule was
  not independently inspected. From the router, TCP port 8080 returned an
  nginx HTTP 200 response and UDP port 5353 returned a DNS `NOERROR` response
  via the Gateway IP; the backend identities were not independently verified.
- **Cilium operator stability:** on 2026-12-29 both operator replicas were
  running but had 69 and 74 restarts. The worker-2 replica's previous log
  showed API requests to the load balancer timing out, followed by loss of
  its leader lease. The underlying cause is not yet known.
- **Failover:** worker-1's next hop disappeared while the other four
  remained; its BGP session and kernel next hop later returned, and the
  node, Cilium agent and Envoy became Ready. A Windows HTTP monitor observed
  one timeout in 594 requests; the monitor ended before BGP recovery and
  did not establish the timeout's cause or exact withdrawal time.
- **Application traffic:** the existing HTTP/HTTPS path uses Nginx Proxy
  Manager and ingress-nginx NodePorts. The repository configures a Cilium
  shared Gateway and cert-manager. Flux reported their configuration applied;
  cert-manager operation remains unverified.
  The shared Gateway received `198.18.0.1` from its IPv4 pool. One HTTP
  request from the FRR VM succeeded after persistent activation. A Windows
  client received HTTP 200 on the public IPv4 HTTP test port. During a
  separate temporary activation it also received HTTP 200 through the TCP
  test proxy and DNS `NOERROR` through the UDP test proxy. The temporary VM
  configuration was rolled back, and the operator reported removing the
  CloudStack rules. Public HTTPS remains unverified.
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
   rejected. On 2026-12-23, a temporary HTTPRoute remained `Accepted=True` and
   its backend continued serving HTTP 200 through the Gateway NodePort for
   90 seconds after its namespace's allow label was removed. Treat this as a
   production isolation blocker. A separate temporary route became rejected
   after an annotation, and its traffic stopped by the next 10-second sample;
   this supports, but does not prove, missed reconciliation. After upgrading
   to `1.21.0-pre.5`, a repeat HTTP NodePort test without annotation showed
   rejection and HTTP 404 by the 10-second sample through 90 seconds. Traffic
   still returned HTTP 200 at the first sample. Verify other paths, route
   types, sustained behavior and production readiness before relying on the
   selector. Two allowed temporary namespaces also attached HTTPRoutes for the
   same hostname; subsequent requests reached both backends. Exclusive
   hostname ownership was not enforced for that tested HTTP path before the
   admission policy.
   The repository defines a namespace-based suffix policy for HTTPRoutes and
   GRPCRoutes on the shared Gateway. An isolated temporary policy passed
   selected API admission tests on 2026-12-26. Flux then applied the permanent
   policy and binding, which passed selected HTTPRoute update and GRPCRoute
   create dry runs; the demo returned HTTP 200 through control-1's IPv4
   NodePort. Admission does not revalidate existing routes; maintain their
   inventory. Selected impersonated ServiceAccount RBAC and admission checks
   passed, including denial of namespace-label patches. A temporary
   Secret-bound token also authenticated on control-1 and passed selected
   permission and admission tests; its Secret was deleted afterward. Neither
   test verifies real tenant credential delivery, remote login, or all
   privileges. The demo role grants TCP/UDP route
   management. Each current TCP/UDP listener is restricted to the demo backend
   namespace. On 2026-12-26 an isolated Gateway and then the shared Gateway
   accepted owner routes and rejected routes from another allowed namespace;
   selected IPv4 NodePort traffic checks passed. This does not verify
   TCP/UDP label-revocation behavior or automatically allocate other ports.
   Tenant identity and RBAC, Gateway attachment alternatives, and broader
   TCP/UDP port ownership remain separate isolation requirements. The Shores
   of Ebaria Flux Kustomization now uses a scoped reconciliation identity;
   its protected Namespace and Ingress are owned by infrastructure and app
   pruning remains disabled. A temporary token for its separate HTTPRoute
   author authenticated and passed selected permission and admission checks.
   Infrastructure applied the Gateway access label to the same protected
   Namespace; the existing Ingress returned HTTP 200 in three samples. A
   temporary Shores HTTPRoute attached, returned HTTP 200 through the Gateway
   NodePort and was deleted; its hostname then returned HTTP 404. Credential
   delivery and other Gateway paths remain unverified. A separate route-only
   Flux identity was deployed with reconciliation suspended and passed
   selected impersonated checks. Its platform-repository source was verified
   while suspended. The enabled route reconciler subsequently became Ready,
   the permanent HTTPRoute was accepted and its references resolved, and
   three Gateway NodePort requests returned HTTP 200. Public DNS, HTTPS and
   external reachability remain unverified. The app Flux source was
   moved from GitHub to the tenant directory; its Deployment and Service
   retained their UIDs and the existing Ingress returned HTTP 200. Pruning is
   disabled, so removed route YAML requires manual
   cleanup. Workload,
   Service exposure, network and namespace-resource isolation must be designed
   and verified before trusting the team to modify applied app manifests.
   On 2026-12-26 the operator reported that the team could push directly to
   the app's `main` branch and accepted the risk of leaving automatic app
   reconciliation enabled while containment is improved. The operator later
   clarified that the current objective is a platform-controlled
   demonstration simulating a team.
   Let's Encrypt HTTP-01 was selected in place of DNS-01; its staging
   manifests are prepared but remain suspended and unverified. Design a public
   port 80 path and verify the temporary solver route before testing staging
   issuance and renewal or configuring a public certificate. The staging
   certificate Secret is in the Shores namespace, not the Gateway namespace.
   Design the public TCP/UDP paths
   separately; do not assume Nginx Proxy Manager handles UDP.
4. **Prove the migration and failure behavior.** Migrate an existing Ingress
   application while a continuous load test measures downtime. Power off a
   traffic-serving node, measure route withdrawal and failed requests, tune
   the configuration and repeat. Keep reproducible scripts and record results,
   decisions, alternatives, issues and AI use. Explain the choices of Cilium
   BGP versus MetalLB, BGP versus Layer 2, and the Gateway implementation.
5. **Make the result reproducible.** Document and demonstrate a clean rebuild
   from Git, including credential bootstrap, and confirm the GitHub classroom
   repository requirement. On 2026-12-23, `nix flake check --no-build path:.`
   evaluated the reorganized configuration and checks in WSL. This did not
   build the derivations or demonstrate a clean rebuild.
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

The dated rollout observations are in the
[historical readiness evidence](docs/history/READINESS_EVIDENCE.md). Recheck
live state before acting. Kubernetes `kube-proxy --cleanup` can also affect
IPVS and nftables; review the evidence and current configuration before
cleanup.

Cilium supports a
[per-node rollout](https://docs.cilium.io/en/v1.20/configuration/per-node-config/#example-kubeproxyreplacement-rollout),
but its example assumes kube-proxy is a Kubernetes DaemonSet. This cluster
uses NixOS systemd services, and secondary control-plane services are
explicitly enabled in the flake. Do not apply the DaemonSet patch or delete
iptables rules from the upstream example to this cluster.

- Before activation, confirm worker-1 management access and the external
  application path, record the current system generation, and preserve a
  working rollback configuration. Generation 24 was current at the check in the
  [rollout evidence](docs/history/READINESS_EVIDENCE.md); do not assume it
  remains current indefinitely.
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

## Historical baseline: 2026-12-11

The [historical readiness evidence](docs/history/READINESS_EVIDENCE.md#historical-baseline-2026-12-11)
records the pre-Cilium baseline.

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
`modules/kubernetes/easy-certs-fix.nix` removes Kubernetes `system:` identity CNs from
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
`modules/network/firewall.nix` for the three current nodes. API `6443` and CFSSL `8888`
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
baseline denies all BGP routes and starts bgpd with `-n`; the BGP tables and
kernel BGP routes were empty. On 2026-12-29 a temporary test with an allowed
test prefix showed five BGP multipaths and five kernel next hops despite
`-n`. The baseline was restored and no IPv4 BGP kernel routes remained.
The cause of that unexpected installation remains unverified. The operator
subsequently selected `198.18.0.1/32` for the Gateway and persistently
enabled a route-installing configuration restricted to that prefix. Five
kernel next hops and an HTTP response from the router were observed.
CloudStack forwarding and external connectivity remain unverified;
co-locating FRR with HAProxy also shares their failure domain.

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

**Status:** the Headlamp server was observed deployed by Flux at revision
`4c66060` using chart `0.46.0`. The chart's `view` binding is supplemented by
a separate `cluster-admin` binding for the Headlamp ServiceAccount. Helm
operations and shared service-account authentication are disabled in the
chart. A temporary Ingress for
`headlamp.iswleuven.be` is active. The operator reports that NPM has an Access
List and HTTPS, DNS points to NPM, and TCP NodePort `31644` is restricted to
NPM's private IP `10.1.1.3`.

Desktop uses a short-lived Headlamp ServiceAccount token with cluster-admin
permissions; a newly requested 24-hour token worked on 2027-01-01. Tokens can
read Secrets and perform cluster-wide administrative actions. On that date,
`kubectl top nodes` reported the Metrics API unavailable, so Headlamp's
CPU/memory usage should not be assumed to be accurate. On 2026-12-09, both
kubelet serving certificates were verified against the cluster CA, with DNS
SANs matching their node names. This confirms the current kubelet TLS chain
works, but does not replace the planned managed PKI before production. When
adding Metrics Server later, provide it the public cluster CA certificate,
prefer node `Hostname` addresses, and keep kubelet TLS verification enabled.
If Headlamp returns to read-only permissions, it will also need `get`/`list`
access to the metrics API. For multiple users or administrative actions, use
per-user Kubernetes credentials or OIDC so the API server enforces each user's
RBAC. NPM proxies
HTTP to worker `10.1.1.71:31644`, with its Access List enabled and TLS
terminated at NPM. Do not rely on a Kubernetes token as a perimeter control or
publish an unauthenticated administrative UI. Local changes prepare removal of
the server and Ingress; they have not yet been deployed. The NPM proxy host
requires separate review and cleanup.

On 2026-12-30 the operator reported the shipped Prometheus plugin 0.9.1 as
loaded and a forbidden error when Headlamp listed CRDs as
`system:serviceaccount:headlamp:headlamp`. The repository prepares a
ClusterRole and binding granting that account `get`, `list`, and `watch`
on cluster-wide CRD definitions, including their schemas. It does not grant
CRD writes or install Prometheus. At preparation time it had not been applied
or verified live; Flux's apps reconciliation can apply it after a push, so its
status and effective access must then be checked.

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
