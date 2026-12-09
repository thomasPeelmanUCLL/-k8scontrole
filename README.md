# nixos-k8s-fleet

NixOS + Kubernetes fleet on Apache CloudStack (ISW Cloud).

- Primary remote: GitLab (`git.iswleuven.be`). This GitHub repo is a standby mirror.
- CNI: Flannel on the existing cluster; Calico dual-stack is configured for a
  clean rebuild.
- GitOps: Flux, one path per cluster under `clusters/`.
- Updates: Renovate (runs on the primary only).

## Current cluster

The `lab` cluster currently has two NixOS machines:

| Node | Role | Scheduling |
| --- | --- | --- |
| `k8s-control-1` | Kubernetes control plane | Marked unschedulable |
| `k8s-worker-1` | Kubernetes worker | Runs application workloads |

This is a small, single-control-plane cluster, not a highly available production
topology. Loss of the control-plane node interrupts cluster management; loss of
the worker makes workloads unschedulable or unavailable.

The intended capacity progression is:

1. Keep the current one-control-plane, one-worker cluster while hardening it.
2. Add a second worker for workload capacity and worker-level redundancy.
3. Grow to three control-plane nodes and two workers for a control-plane HA
   target.

The first two stages still have a single control-plane failure point. Before
stage 3, validate the Kubernetes distribution's multi-control-plane/etcd
procedure and establish a stable API endpoint in front of the control-plane
nodes; the current configuration points clients at the single control-plane
IPv4 address. The NixOS Kubernetes `easyCerts` setup does not support
multi-master clusters, so stage 3 requires replacing it with a supported
HA-capable PKI/control-plane design, not just adding two hosts. See the
[NixOS Kubernetes documentation](https://wiki.nixos.org/wiki/Kubernetes).

The selected direction is to keep the NixOS-native Kubernetes components and
design custom HA rather than migrate to another Kubernetes distribution. That
HA design has not yet been validated or implemented.

The cluster uses IPv4 and IPv6 pod and service ranges defined in
[`cluster-vars.nix`](./cluster-vars.nix). Node IPv4 addresses are obtained by
DHCP; node IPv6 addresses are configured statically. Flannel provides pod
networking on the existing cluster. The repository now configures Calico as
the full dual-stack CNI for a clean rebuild, replacing Flannel and enabling
Kubernetes NetworkPolicy enforcement when policies are defined. This has not
been deployed or validated against CloudStack. See the
[Calico dual-stack documentation](https://docs.tigera.io/calico/latest/networking/ipam/ipv6).
CloudStack CCM and CSI manifests are retained under `infrastructure/cloudstack`
but are not enabled by default. Kubernetes and Calico do not need CloudStack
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

- [`flake.nix`](./flake.nix) builds one NixOS configuration per entry in
  `vars.hosts`; `nix flake check` evaluates the configured host builds.
- [`cluster-vars.nix`](./cluster-vars.nix) contains cluster-wide network
  settings and each node's role and addresses.
- [`modules/`](./modules/) contains shared NixOS settings and the Kubernetes
  control-plane, worker, firewall, and Calico configuration.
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

- **Availability:** there is one control-plane node and one schedulable worker.
  Additional nodes alone do not provide HA; control-plane quorum, placement,
  failure domains, and ingress availability must be designed together.
- **Certificates:** the control-plane uses the NixOS Kubernetes module's
  `easyCerts` option, explicitly marked as a lab convenience in
  [`modules/control-plane.nix`](./modules/control-plane.nix). Replace this with
  an intentionally managed certificate authority and rotation process before
  production use. The selected direction is to replace `easyCerts` during a
  clean rebuild with a private cluster CA whose root remains offline; this is
  not configured yet. Host certificate delivery is planned through
  `sops-nix` with a dedicated age identity per host. The issuing/intermediate
  CA will be online under the offline root, using NixOS CFSSL/certmgr on the
  control-plane for the initial single-control-plane stage. This is not
  configured yet; trust distribution, expiry monitoring, and renewal still
  need design. Kubernetes certificates are separate from website TLS at NPM.
- **Network access:** [`modules/firewall.nix`](./modules/firewall.nix) allows
  Kubernetes and Calico Typha (TCP 5473) and VXLAN (UDP 4789) ports on the node
  interface and has a TODO to restrict sources. Review host and CloudStack
  network rules together. The host firewall trusts Calico pod interfaces to
  preserve pod-to-host access; configure Calico host-endpoint policy before
  tightening this trust.
  The selected direction is a per-source
  allowlist. The NPM instance's private IPv4 address has been identified, but
  the administrator/VPN source and exact node-network ranges still need
  confirmation; no firewall rules have been changed. Remote `kubectl` access
  will use a VPN to the private API; a public TCP `6443` forward is not planned.
  The VPN implementation and address range are not configured. Use a stable
  private DNS alias for the API, initially resolving to the single
  control-plane and later to the HA endpoint; the DNS name and HA endpoint are
  not selected yet. The replacement API certificate must include that alias,
  and the host firewall must allow `6443` only from cluster nodes and the
  VPN/admin network. Restrict the CFSSL issuer port (`8888`) to cluster nodes;
  it must not be exposed publicly.
- **Secrets:** the credentials referenced by Flux and the CloudStack
  controller are not currently defined in this repository. Until SOPS is
  configured, provision them separately and document their secure rotation;
  do not commit plaintext credentials.
- **Secrets decision:** target SOPS with age-encrypted manifests for
  Kubernetes secrets and `sops-nix` for NixOS host secrets, including
  certificates. These are not configured yet. Keep age private keys outside
  Git, use a dedicated age identity per host, protect and back them up securely,
  and provision the initial Flux source credential through a separate secure
  bootstrap process. The private CA root signing key must remain offline.
- **Backups:** CloudStack VM/instance snapshots are selected for now, but no
  snapshot schedule, retention policy, or tested restore procedure is
  configured here. VM snapshots alone are not a complete etcd and
  persistent-volume backup strategy; that remains a production-readiness gap.
  If CloudStack CSI is enabled, its manifests do not include the
  VolumeSnapshot controller, CRDs, or a VolumeSnapshotClass; CSI volume
  snapshots would need to be configured and validated separately. CloudStack
  snapshots may also share the provider failure domain.
- **Operations and isolation:** Calico 3.33.1 is configured in Flux as the
  full dual-stack CNI and replaces Flannel in the NixOS host configuration.
  This is a clean-rebuild target, not a live migration; the existing cluster is
  still running Flannel. No workload NetworkPolicy objects have been defined,
  so installing Calico alone will not isolate workloads. Before cutover,
  validate the existing pod/service CIDRs, CloudStack routing, node IPv6
  forwarding, kernel VXLAN support, firewall rules, and MTU; then test
  pod-to-pod and service traffic over both IPv4 and IPv6, plus policy
  enforcement. Establish monitoring, incident response, and workload isolation
  before relying on the cluster for important workloads.
- **Monitoring decision:** run Prometheus/Grafana in-cluster for metrics.
  This is not configured yet. Discord is the selected chat notification
  destination, but the webhook is not configured. No external uptime monitor
  was selected, so a full cluster/NPM outage could silence in-cluster alerts.

## Calico clean-rebuild bootstrap

The configured Calico version is 3.33.1, which is tested with Kubernetes 1.36.
The control-plane configuration provides `kubectl` and Helm. The CRD chart is
too large to store as a Helm release in Kubernetes' 1 MiB Secret limit, so
Flux applies its rendered CRDs server-side from `infrastructure/calico-crds`.
The first install must happen before Flux bootstrap because Flux cannot run
until the CNI is installed. From a trusted shell with API access and a
cluster-admin kubeconfig, run these commands from the repository root:

```sh
kubectl apply --server-side --force-conflicts \
  --field-manager=kustomize-controller -k infrastructure/calico-crds
helm repo add projectcalico https://docs.tigera.io/calico/charts
helm repo update
helm upgrade --install calico projectcalico/tigera-operator \
  --version v3.33.1 --namespace tigera-operator --create-namespace \
  --values infrastructure/calico/values.yaml
```

The checked-in CRD manifest is rendered from the pinned chart. To update it
when upgrading Calico, regenerate it with the Kubernetes 1.36 API version
enabled, then validate the rendered Kustomize directory:

```sh
helm template calico-crds projectcalico/projectcalico.org.v3 \
  --version v3.33.1 \
  --api-versions admissionregistration.k8s.io/v1/MutatingAdmissionPolicy \
  > infrastructure/calico-crds/projectcalico-crds.yaml
kubectl kustomize infrastructure/calico-crds
```

Wait for Calico to become healthy and both node and IPv4/IPv6 connectivity
checks to pass before bootstrapping Flux. Flux reconciles the CRDs through a
dedicated Kustomization before the infrastructure Kustomization, and adopts
the `calico` Helm release. This branch's Flux source points to
`feat/calico-dual-stack` so it can reconcile these resources. Do not apply this
CNI change to the existing Flannel cluster; rebuild the cluster with the new
NixOS configuration first.

The kubelet uses the `kube-dns` Service IP, and CoreDNS is managed by Flux
under `infrastructure`. Bootstrap CoreDNS before Flux so the source controller
can resolve the Git repository hostname. Apply the same manifest that Flux
will later reconcile:

```sh
kubectl apply --server-side --force-conflicts \
  --field-manager=kustomize-controller -f infrastructure/coredns.yaml
kubectl rollout status deployment/coredns -n kube-system --timeout=180s
```

Calico's CNI binaries and config use `/var/lib/cni/bin` and
`/var/lib/cni/net.d`, matching the containerd configuration. The NixOS kubelet
startup script clears `/opt/cni/bin`, and NixOS manages `/etc/cni/net.d`; using
separate paths keeps Calico's CNI installation intact across kubelet restarts
and NixOS activations.

## Validation

Build and check the declared NixOS configurations with:

```sh
nix flake check
```
