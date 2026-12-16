# nixos-k8s-fleet

NixOS + Kubernetes fleet on Apache CloudStack (ISW Cloud).

- Primary remote: GitLab (`git.iswleuven.be`). This GitHub repo is a standby mirror.
- CNI: Cilium runs on all five registered nodes. Basic dual-stack pod connectivity and IPv4
  API access passed after the migration; further validation remains.
  The cluster still has outstanding production-hardening work; see
  [`PRODUCTION_READINESS.md`](./PRODUCTION_READINESS.md).
- GitOps: Flux, one path per cluster under `clusters/`.
- Updates: Renovate (runs on the primary only).
- Intended end product: [`docs/TARGET_ARCHITECTURE.md`](./docs/TARGET_ARCHITECTURE.md).
- Layer-by-layer explanations: [`docs/layers/`](./docs/layers/README.md).

## Current cluster

The `lab` cluster currently has five registered Kubernetes nodes:

| Node | Role | Scheduling |
| --- | --- | --- |
| `k8s-control-1` | Kubernetes control plane | Marked unschedulable |
| `k8s-control-2` | Control plane; node recently joined | Target configures NoSchedule taints |
| `k8s-control-3` | Control plane; node recently joined | Target configures NoSchedule taints |
| `k8s-worker-1` | Kubernetes worker | Runs application workloads |
| `k8s-worker-2` | Kubernetes worker | Schedulable |

This is a small cluster, not a verified highly available production topology.
All three control planes are configured as HAProxy API backends and published
as Kubernetes API Service endpoints. Control-2 and control-3 are registered
and Ready. API failover remains untested; loss of either worker reduces
workload capacity.

The repository targets NixOS 26.11 and Kubernetes 1.37.2. On 2026-12-16,
`kubectl get nodes` reported Kubernetes 1.37.2 and NixOS 26.11 for all five
registered nodes. Cilium 1.20
does not list Kubernetes 1.37 among its tested versions, so compatibility
still requires validation. The live etcd cluster runs 3.7.4; a tested etcd
snapshot and recovery procedure are still needed. Rolling back a NixOS
generation alone may not roll back etcd data. Keep `system.stateVersion` at
its existing value; it is not the NixOS release selector.
`flake.lock` pins the stable branch revision; review Kubernetes compatibility
and update `k8sVersion` when a lock update changes its package version.

Control-2's node joined, and its kubelet proxy health check passed from
control-1 after the hostname mapping was deployed.
Certificate renewal, API failover, and control-plane recovery remain unverified.

The API load-balancer VM remains a single failure point. The shared
`apiserverAddress` in `cluster-vars.nix` targets the HAProxy VM at
`10.1.1.248`, and the active node configurations now use it. `masterAddress`
remains control-1 for etcd endpoints. No redundant private VIP or DNS name is
configured.
The control-plane definitions bind to each host's own addresses, and kubelet
firewall rules derive from the declared control-plane hosts. The repository
now configures a staged shared-CA PKI using the existing CA and control-1
CFSSL issuer, with explicit certmgr specs and the stable service-account key.
It opts out of NixOS `easyCerts`, which does not support multi-master clusters.
This configuration has been built and deployed: control-1 runs the
peer-preparation target, and control-2 and control-3 run their api-active
targets. Their API servers are configured in HAProxy and published to the
Kubernetes Service. Their controller managers and
schedulers participate in leader election. In controlled tests, control-2
acquired and renewed each lease after the corresponding control-1 service was
stopped. Control-3 takeover and API failover remain untested.
Three etcd voters are now live across control-1, control-2, and control-3; two
voters alone would not provide quorum. Control-plane 2 and 3 have buildable
Flake configurations. Their default configurations stage certificate issuance only:
etcd and Kubernetes services are disabled.
Dedicated `etcd-member-k8s-control-2` and `etcd-member-k8s-control-3` targets
enable only etcd and must be applied only after the matching learner is added
to the live cluster. Control-1's `etcd-peer-prep-k8s-control-1` target opens a
restricted peer listener; it is active now.
These staged targets do not join members or enable their Kubernetes services.
The three-voter etcd membership and controlled single-member outage/recovery
test have completed on the live cluster; unplanned host-loss behavior remains
untested. The API endpoint also remains a single point of failure.
See the
[NixOS Kubernetes documentation](https://wiki.nixos.org/wiki/Kubernetes).

The selected direction is to keep the NixOS-native Kubernetes components and
use a custom shared-CA PKI rather than migrate to another Kubernetes
distribution. Issued API certificates and local etcd access were checked on
the secondary nodes, but live renewal and multi-control-plane operation have
not yet been validated.

The cluster uses IPv4 and IPv6 pod and service ranges defined in
[`cluster-vars.nix`](./cluster-vars.nix). Node IPv4 addresses are obtained by
DHCP; node IPv6 addresses are configured statically. All three hosts have
Cilium CNI configuration. Cross-node IPv4 and IPv6 pod ping and IPv4 API
access passed; the Calico release and CNI files were removed. See
[`CILIUM_MIGRATION.md`](./docs/history/CILIUM_MIGRATION.md) for the risks and current status.
The cluster still needs CloudStack routing, firewall, and MTU validation.
CloudStack CCM and CSI are not configured. Kubernetes and the CNI do not need
CloudStack API credentials; a provider integration would need separate setup
if workloads later require provider-managed load balancers or volumes.

The prepared configuration makes CFSSL wait for IPv4 network readiness and
retry if its configured bind address is not yet available. Check
`systemctl status cfssl` if certificate management fails after startup.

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

### BGP router preparation

The optional `bgp-router-stage-k8s-lb-1` target prepares FRR on the API
load-balancer VM for the three registered nodes. It uses private ASNs 64512
for the router and 64513 for nodes, restricts TCP 179 to those nodes, denies
all BGP route imports and exports, and disables kernel route installation by
bgpd. It does not enable Cilium BGP, allocate VIPs, or provide service
reachability. On 2026-12-16, this target was tested and switched on the
load-balancer VM. FRR and HAProxy were active; the peers were not established.
TCP 179 was reachable from control-1 over IPv4 and IPv6, and the Kubernetes API
remained ready through HAProxy with all three registered nodes Ready.

The `bgp-router-stage-runtime` check starts FRR in a disposable VM without
network interfaces and checks the staged configuration. It does not test
peering, route filtering with actual peers, or CloudStack connectivity.

The staged router shares the API proxy's failure domain. Validate CloudStack
forwarding and obtain approved VIP ranges before enabling route exchange.
Once the stage is active, applying the ordinary `k8s-lb-1` target would remove
FRR; choose the target deliberately.

The intended near-term direction is to keep NPM as the public edge and use a
Kubernetes `LoadBalancer` Service for a shared Gateway. Cilium-managed service
addresses and BGP advertisements are not configured yet. Choose approved,
non-overlapping service address ranges and verify that NPM and other intended
clients can route to them through FRR. Do not assume CloudStack routes a
service address merely because Cilium allocates it.

### Course baseline

Flux is used instead of Argo CD with the lecturer's approval. The required
one-command rebuild from Git has not yet been documented or verified; host
provisioning and the Flux source credential still require separate steps.
The assignment also requires the classroom GitHub repository: confirm that the
current GitLab-primary workflow and GitHub mirror satisfy that requirement.

## Configuration and reconciliation

- [`flake.nix`](./flake.nix) builds a NixOS configuration per active host and
  staged control-plane target; `nix flake check` evaluates all of these builds
  and runs the checks defined in [`tests/flake-checks.nix`](./tests/flake-checks.nix).
- Control-plane 2 and 3 can be evaluated individually with
  `nix build .#nixosConfigurations.k8s-control-2.config.system.build.toplevel`
  and the corresponding `k8s-control-3` attribute. Both run the PKI-only
  configuration. Do not apply those defaults to the live secondaries: they
  would disable their etcd and API services.
- `api-stage-k8s-control-2` and `api-stage-k8s-control-3` were used to test
  additional API servers against their existing local etcd. They
  leave controllers, scheduler, kubelet, proxy, and the local
  issuer disabled. The staged API server uses
  `--endpoint-reconciler-type=none` so it does not publish itself through the
  Kubernetes Service; HAProxy is unchanged. Nevertheless, it accesses the live
  shared cluster and can write cluster state.
- `controller-stage-k8s-control-2` and `controller-stage-k8s-control-3`
  additionally enable leader-elected controller managers and schedulers,
  connecting to their local API servers. These earlier targets leave
  kubelet, proxy, and the local issuer disabled and do not add either API
  server to HAProxy or the Kubernetes Service. Applying an earlier API-only
  target would stop the secondary controller and scheduler.
- `api-active-k8s-control-2` and `api-active-k8s-control-3` are active. They
  run kubelet and kube-proxy and publish each API through the Kubernetes
  Service using lease-based endpoint reconciliation. HAProxy uses
  `api-ha-stage-k8s-lb-1`, which retains the FRR stage.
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
  this repository and must be provisioned separately.

Adding a NixOS node requires a `hosts` entry in `cluster-vars.nix` and a
`hosts/<name>/hardware-configuration.nix` file. A Kubernetes node must also be
joined to the cluster; the worker module documents the join step. This
repository does not currently document an automated host deployment or
recovery procedure.

### API load balancer

`k8s-lb-1` runs at `10.1.1.248` with IPv6
`2001:6a8:2880:1483:1:ff:fed6:2c`. Its HAProxy configuration accepts API
connections from `10.1.1.0/24` on IPv4 port 6443 and forwards TCP to active
control-plane hosts only. Health checks test TCP connectivity, not API
readiness. No IPv6 API listener is enabled. The node configurations direct
API clients through HAProxy; adding the load balancer does not join the
staged control planes.

The provisioned VM's generated hardware configuration is in
[`hosts/k8s-lb-1/hardware-configuration.nix`](./hosts/k8s-lb-1/hardware-configuration.nix).
Its reported root filesystem, BIOS boot, `/dev/sda`, `ens3`, state version
`26.05`, and DHCP address match the target configuration. Verify these again
before activation if the VM is rebuilt. On 2026-12-16, the NixOS configurations
and admin kubeconfigs were switched to HAProxy. A TLS-verified `kubectl` probe
through the proxy returned API `/readyz` `ok`, and all three Kubernetes nodes
were Ready using the updated kubeconfig. A later check showed control-1's
default `sudo kubectl` context pointing directly to control-1, while an explicit
HAProxy override still passed. The single load balancer and its single backend
are not highly available.

## Production-readiness notes

Treat the current configuration as a lab setup until the following are
addressed for the intended availability and threat model:

- **Availability:** there is one control-plane node and two schedulable workers.
  The API server has experienced recurring restarts at roughly 31-minute intervals.
  Additional nodes alone do not provide HA; control-plane quorum, placement,
  failure domains, and ingress availability must be designed together.
- **Certificates:** the control-plane configuration now opts out of NixOS
  `easyCerts` and uses explicit certmgr specs with the existing shared CA and
  control-1 CFSSL issuer. The staged configurations are deployed, but live
  renewal remains unverified. Workers still use `easyCerts`; the targeted certmgr
  SAN correction in [`modules/easy-certs-fix.nix`](./modules/easy-certs-fix.nix)
  remains applicable to them. Validate issuance and renewal before adding the
  staged control planes to normal API traffic or using this design in production.
  The unused private-CA configuration was removed; its public certificates and
  encrypted issuer backup remain in the repository.
  Kubernetes certificates are separate from website TLS at NPM.
- **HA PKI preparation:** [`pki/kubernetes-ca.pem`](./pki/kubernetes-ca.pem)
  is the public certificate of the active CA, verified against control-1's
  CFSSL and Kubernetes CA fingerprints. It is not the earlier
  [`pki/root-ca.pem`](./pki/root-ca.pem). The `kubernetes-ca-fingerprint`
  flake check verifies its SHA-256 fingerprint. The active control-1
  configuration stops certmgr from replacing the existing service-account
  signing key and uses it to sign and verify tokens. This requires the existing
  key and restarts the API server when applied. Signing-key rotation must be a
  separate, coordinated operation; the key is not renewed automatically.
  Planned control planes use the pinned CA and control-1 CFSSL for automatic
  certificate issuance and renewal, with no local CA. Each node needs the
  CFSSL token and shared signing key provisioned securely; these secrets must
  not be committed. The signing key must match
  [`pki/service-account-public.pem`](./pki/service-account-public.pem).
  The secrets on control-2 and control-3 were copied after control-1's
  stable-key change was applied and verified. A token holder can request
  privileged certificates. Renewal
  depends on control-1 and stops while its issuer is unavailable, though
  already-issued certificates remain valid until expiry. Both planned nodes
  have issued kubelet client certificates verified against the pinned CA.
  On 2026-12-16 their API certificates verified for their own IPv4 addresses
  and HAProxy, and their API-server client credentials reached local etcd.
  The checked API certificates expire on 2027-01-14.
  Their default configs keep Kubernetes and etcd systemd services disabled;
  the `api-active` targets are deployed instead. Live renewal has not yet
  been observed and still needs validation.

  For a future replacement node, after verifying the SSH host key for
  control-1, run this once on the new control-plane node. It requires SSH
  access to control-1 as `tom` and passwordless sudo on both hosts.

  ```bash
  (
    set -euo pipefail
    case "$(hostname -s)" in
      k8s-control-2) expected=10.1.1.178 ;;
      k8s-control-3) expected=10.1.1.141 ;;
      *) echo "Run on control-2 or control-3" >&2; exit 1 ;;
    esac
    ip -o -4 addr show | grep -qF "inet $expected/"
    sudo -n true
    sudo mkdir -p /var/lib/kubernetes/secrets
    for file in apitoken.secret service-account-key.pem; do
      dest="/var/lib/kubernetes/secrets/$file"
      if sudo test -e "$dest" || sudo test -L "$dest"; then
        echo "Refusing to overwrite $dest" >&2
        exit 1
      fi
    done
    ssh -T tom@10.1.1.237 \
      'test "$(hostname -s)" = k8s-control-1 && ip -o -4 addr show | grep -qF "inet 10.1.1.237/"'
    for file in apitoken.secret service-account-key.pem; do
      dest="/var/lib/kubernetes/secrets/$file"
      if ! ssh -T tom@10.1.1.237 "sudo -n cat /var/lib/kubernetes/secrets/$file" |
        sudo -n sh -c 'umask 077; set -C; cat > "$1"' sh "$dest"; then
        echo "Copy failed; inspect $dest before retrying." >&2
        exit 1
      fi
    done
    echo "Secrets copied; do not display them."
  )
  ```

  Bootstrap checks the token and signing key before starting certmgr. Do not
  copy the CA private key. A failed transfer can leave an incomplete file; the
  command refuses to overwrite it on retry. Control-2 and control-3 were
  provisioned using SFTP via a trusted computer instead. Any temporary
  plaintext copies on the issuer, destination, and computer must be removed
  after transfer.
- **Network access:** the host firewall source-restricts Kubernetes API
  (`6443`), CFSSL (`8888`), kubelet (`10250`), and CNI tunnel and health
  traffic to the current node addresses. Control-1 also allows the two
  planned control-plane addresses to reach CFSSL for the PKI-only stage.
  Source-specific rules for the two planned addresses on API, kubelet, and
  Cilium ports were rolled out and checked on all five nodes. Both staged
  APIs reached each registered kubelet; Cilium connectivity from the planned
  control planes remains untested.
  The control-plane API is not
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
- **Secrets:** the Flux credential is not currently defined in this repository.
  An inactive SOPS-encrypted issuer-key backup is retained, but Flux SOPS
  decryption is not configured.
  Continue provisioning Kubernetes credentials separately; do not commit
  plaintext credentials.
- **Secrets decision:** target SOPS with age-encrypted manifests for
  Kubernetes secrets and `sops-nix` for other NixOS host secrets. The new
  control-plane PKI bootstrap instead uses the one-time SSH copy above.
  The `sops-nix` module uses a dedicated key path on each host;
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
  If CSI is configured later, its snapshot controller, CRDs, and
  VolumeSnapshotClass must be configured and validated separately. CloudStack
  snapshots may also share the provider failure domain.
- **Operations and isolation:** Flux reconciliation is active and Ready.
  CNI files are configured under `/var/lib/cni`
  to survive NixOS kubelet cleanup. Cilium's configured policy mode is
  `default`; policy behavior and comprehensive connectivity remain unverified.
  The host firewall retains filtering, with reverse-path checks in loose mode
  to accommodate Cilium overlay routing.
  Re-run dual-stack smoke tests after changes, and
  validate CloudStack routing, node IPv6 forwarding, kernel VXLAN support,
  firewall rules, and MTU. Establish monitoring, incident response, and
  workload isolation before relying on the cluster for important workloads.
- **Monitoring decision:** run Prometheus/Grafana in-cluster for metrics.
  This is not configured yet. Discord is the selected chat notification
  destination, but the webhook is not configured. No external uptime monitor
  was selected, so a full cluster/NPM outage could silence in-cluster alerts.

## CNI bootstrap

The Cilium configuration has not been validated as a clean-rebuild bootstrap.
See [`CILIUM_MIGRATION.md`](./docs/history/CILIUM_MIGRATION.md) before changing the live cluster.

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
