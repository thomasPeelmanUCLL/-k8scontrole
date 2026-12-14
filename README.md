# nixos-k8s-fleet

NixOS + Kubernetes fleet on Apache CloudStack (ISW Cloud).

- Primary remote: GitLab (`git.iswleuven.be`). This GitHub repo is a standby mirror.
- CNI: a migration from Calico 3.33.1 to Cilium is in progress. Worker 2
  uses Cilium but remains cordoned because pod-originated connectivity fails.
  The cluster still has outstanding production-hardening work; see
  [`PRODUCTION_READINESS.md`](./PRODUCTION_READINESS.md).
- GitOps: Flux, one path per cluster under `clusters/`.
- Updates: Renovate (runs on the primary only).

## Current cluster

The `lab` cluster currently has three active NixOS machines:

| Node | Role | Scheduling |
| --- | --- | --- |
| `k8s-control-1` | Kubernetes control plane | Marked unschedulable |
| `k8s-worker-1` | Kubernetes worker | Runs application workloads |
| `k8s-worker-2` | Kubernetes worker | Cordoned during Cilium migration |

This is a small, single-control-plane cluster, not a highly available production
topology. Loss of the control-plane node interrupts cluster management; loss of
either worker reduces workload capacity and may make workloads unavailable.

The intended capacity progression is:

1. Keep the one-control-plane, two-worker cluster while choosing and validating
   a private API endpoint and HA-capable PKI.
2. Grow to three control-plane nodes and two workers after the endpoint,
   certificate, and etcd procedures are ready.

The cluster still has a single control-plane failure point. The shared API
endpoint is centralized in `cluster-vars.nix`, but currently points directly
to control 1 (`10.1.1.237`); no private VIP or DNS name has been selected. The
control-plane definitions now bind to each host's own addresses, and kubelet
firewall rules derive from the declared control-plane hosts. This is groundwork
only: the NixOS Kubernetes `easyCerts` setup does not support multi-master
clusters. Before adding control-plane nodes, establish a stable private API
endpoint and replace the cluster-wide `easyCerts` configuration with a
supported PKI/control-plane design.
Three control-plane nodes are needed for safe etcd quorum; two alone do not
provide HA. Control-plane 2 and 3 have buildable Flake configurations, but
remain outside the active cluster inventory. Their configurations still use
the current `easyCerts` setup and are for evaluation/build preparation only;
do not activate them as Kubernetes control planes until the PKI, API endpoint,
and multi-member etcd design are ready. See the
[NixOS Kubernetes documentation](https://wiki.nixos.org/wiki/Kubernetes).

The selected direction is to keep the NixOS-native Kubernetes components and
design custom HA rather than migrate to another Kubernetes distribution. That
HA design has not yet been validated or implemented.

The cluster uses IPv4 and IPv6 pod and service ranges defined in
[`cluster-vars.nix`](./cluster-vars.nix). Node IPv4 addresses are obtained by
DHCP; node IPv6 addresses are configured statically. Control 1 and worker 1
still use Calico; worker 2 has moved to Cilium but its pod-originated traffic
fails. The proposed configuration switches the remaining nodes to Cilium;
it has not yet been deployed or validated. See
[`CILIUM_MIGRATION.md`](./CILIUM_MIGRATION.md) for the risks and current status.
The cluster still needs CloudStack routing, firewall, and MTU validation.
CloudStack CCM and CSI manifests are retained under `infrastructure/cloudstack`
but are not enabled by default. Kubernetes and the CNI do not need CloudStack
API credentials; enable these integrations only if workloads need
CloudStack-managed load balancers or persistent volumes. Check externally
sourced applications for storage requirements before enabling the CSI driver.

Ingress NGINX is configured as a dual-stack `NodePort` service. The configured
ports are `31644` (HTTP) and `31079` (HTTPS); a load balancer or other network
configuration would be needed to expose standard ports externally.

The current external traffic path, as operated outside this repository, is:

```text
Clients (one public IPv4 address and multiple IPv6 addresses)
  -> separate Nginx Proxy Manager (NPM) instance
  -> Kubernetes node addresses / ingress-nginx NodePorts
  -> Kubernetes Services and application pods
```

The NPM instance and its routing configuration are not managed here. Verify
that its upstream targets use the configured ingress-nginx NodePorts and that
CloudStack/network firewalls allow only the intended traffic. NPM is currently
an external dependency and a potential single point of failure; its redundancy
and recovery are outside this repository.

The intended near-term direction is to keep NPM as the public edge. A
Kubernetes `LoadBalancer` Service behind NPM is a possible later improvement,
but is not yet selected or configured. First verify whether the CloudStack
provider can supply a private/reachable backend VIP for NPM and what it supports
for dual-stack traffic. Do not assume that a provider-created public IP can be
used as an internal backend.

## Configuration and reconciliation

- [`flake.nix`](./flake.nix) builds a NixOS configuration per active host and
  staged control-plane target; `nix flake check` evaluates all of these builds.
- Control-plane 2 and 3 can be evaluated individually with
  `nix build .#nixosConfigurations.k8s-control-2.config.system.build.toplevel`
  and the corresponding `k8s-control-3` attribute. Buildable does not mean safe
  to activate: keep them staged until the HA prerequisites above are complete.
- [`cluster-vars.nix`](./cluster-vars.nix) contains cluster-wide network
  settings and each node's role and addresses.
- [`modules/`](./modules/) contains shared NixOS settings and the Kubernetes
  control-plane, worker, firewall, and CNI configurations.
- [`clusters/lab/`](./clusters/lab/) is the Flux entry point. Flux reconciles
  `infrastructure/` first, then `apps/`. Both Flux Kustomizations enable
  pruning, so removing a managed resource from Git can delete it from the
  cluster.
- The `shores-of-ebaria` application is sourced from its own public GitHub
  repository, separately from this cluster repository.
- Flux references a `flux-system` source credential, which is not defined in
  this repository and must be provisioned separately. CloudStack credentials
  are not needed while CCM and CSI are disabled; if enabled, provision
  `cloudstack-secret` in `kube-system` outside Git.

Adding a NixOS node requires a `hosts` entry in `cluster-vars.nix` and a
`hosts/<name>/hardware-configuration.nix` file. A Kubernetes node must also be
joined to the cluster; the worker module documents the join step. This
repository does not currently document an automated host deployment or
recovery procedure.

## Production-readiness notes

Treat the current configuration as a lab setup until the following are
addressed for the intended availability and threat model:

- **Availability:** there is one control-plane node and two workers; worker 2
  is currently cordoned.
  Additional nodes alone do not provide HA; control-plane quorum, placement,
  failure domains, and ingress availability must be designed together.
- **Certificates:** the control-plane uses the NixOS Kubernetes module's
  `easyCerts` option, explicitly marked as a lab convenience in
  [`modules/control-plane.nix`](./modules/control-plane.nix). Replace this with
  an intentionally managed certificate authority and rotation process before
  production use. The selected direction is to replace `easyCerts` during a
  clean rebuild with a private cluster CA whose root remains offline; this is
  not configured yet. The `sops-nix` module and per-host age identity paths are
  configured for future NixOS host secrets; no certificate secrets are
  provisioned yet. The issuing/intermediate CA will be online under the offline
  root, using NixOS CFSSL/certmgr on the control-plane for the initial
  single-control-plane stage. Trust distribution, expiry monitoring, renewal,
  and recovery still need design. Kubernetes certificates are separate from
  website TLS at NPM.
- **Network access:** the host firewall source-restricts Kubernetes API
  (`6443`), CFSSL (`8888`), kubelet (`10250`), and CNI tunnel and health
  traffic to the current node addresses. The control-plane API is not
  open to direct administrator access; MobaXterm SSH access remains available, and
  remote `kubectl` over VPN is a later task. New nodes must be added to
  `cluster-vars.nix` before they can use these services. The host firewall
  trusts pod interfaces for the selected CNI; evaluate host protection before
  tightening that trust. Kubernetes NodePorts are forwarded traffic and must
  be restricted in CloudStack security rules, not by these host input rules.
  The current NPM upstream is HTTP over the private network to worker
  `10.1.1.71:31644`; no public NodePort forward is needed. The reported NPM
  IPv4 address is `10.1.1.3`. A public CloudStack TCP `6443` allow rule is
  reported to serve another service; its owner and traffic path are not yet
  verified. Do not remove it until that dependency is identified, and restrict
  its source to the required network before production. Public SSH forwards on
  ports `1222`/`1223` currently allow `0.0.0.0/0`; restrict these to an
  administrator/VPN source before production. Do not expose the Kubernetes API
  publicly.
  The VPN implementation and address range are not configured. Use a stable
  private DNS alias for the API, initially resolving to the single
  control-plane and later to the HA endpoint; the DNS name and HA endpoint are
  not selected yet. The replacement API certificate must include that alias,
  and the host firewall must allow `6443` only from cluster nodes and the
  VPN/admin network. Restrict the CFSSL issuer port (`8888`) to cluster nodes;
  it must not be exposed publicly.
- **Secrets:** the credentials referenced by Flux and the CloudStack
  controller are not currently defined in this repository. SOPS transport
  plumbing is configured, but no encrypted secret files or Flux SOPS
  decryption are configured yet. Continue provisioning credentials separately
  until those are implemented; do not commit plaintext credentials.
- **Secrets decision:** target SOPS with age-encrypted manifests for
  Kubernetes secrets and `sops-nix` for NixOS host secrets, including
  certificates. The `sops-nix` module uses a dedicated key path on each host;
  [`.sops.yaml`](./.sops.yaml) defines host-specific recipients. Both new
  identities are root-only and have encrypted password-manager backups. The
  worker's pre-existing key has unknown provenance, so it is preserved but not
  trusted or used. Do not commit private keys or plaintext secrets. Provision
  the initial Flux source credential through a separate secure bootstrap
  process. The private CA root signing key must remain offline.
- **Backups:** CloudStack VM/instance snapshots are selected for now, but no
  snapshot schedule, retention policy, or tested restore procedure is
  configured here. VM snapshots alone are not a complete etcd and
  persistent-volume backup strategy; that remains a production-readiness gap.
  If CloudStack CSI is enabled, its manifests do not include the
  VolumeSnapshot controller, CRDs, or a VolumeSnapshotClass; CSI volume
  snapshots would need to be configured and validated separately. CloudStack
  snapshots may also share the provider failure domain.
- **Operations and isolation:** the CNI migration is incomplete. CNI files
  are configured under `/var/lib/cni` to survive NixOS kubelet cleanup.
  Kubernetes and Calico-specific network policies require review during the
  switch; Cilium policy enforcement is currently disabled. Re-run dual-stack
  smoke tests after changes, and
  validate CloudStack routing, node IPv6 forwarding, kernel VXLAN support,
  firewall rules, and MTU. Establish monitoring, incident response, and
  workload isolation before relying on the cluster for important workloads.
- **Monitoring decision:** run Prometheus/Grafana in-cluster for metrics.
  This is not configured yet. Discord is the selected chat notification
  destination, but the webhook is not configured. No external uptime monitor
  was selected, so a full cluster/NPM outage could silence in-cluster alerts.

## CNI bootstrap

The proposed Cilium configuration has not been validated as a clean-rebuild
bootstrap. Do not use the retained Calico manifests as a bootstrap for this
branch: its intended Flux configuration removes Calico resources. See
[`CILIUM_MIGRATION.md`](./CILIUM_MIGRATION.md) before changing the live cluster.

The kubelet uses the `kube-dns` Service IP, and CoreDNS is managed by Flux
under `infrastructure`. Bootstrap CoreDNS before Flux so the source controller
can resolve the Git repository hostname. Apply the same manifest that Flux
will later reconcile:

```sh
kubectl apply --server-side --force-conflicts \
  --field-manager=kustomize-controller -f infrastructure/coredns.yaml
kubectl rollout status deployment/coredns -n kube-system --timeout=180s
```

The CNI binaries and config use `/var/lib/cni/bin` and
`/var/lib/cni/net.d`, matching the containerd configuration. The NixOS kubelet
startup script clears `/opt/cni/bin`, and NixOS manages `/etc/cni/net.d`; using
separate paths keeps the CNI installation intact across kubelet restarts
and NixOS activations.

## Validation

Build and check the declared NixOS configurations with:

```sh
nix flake check
```
