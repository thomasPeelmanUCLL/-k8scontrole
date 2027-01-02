# Storage

## What this layer does

etcd stores Kubernetes cluster state. Applications may separately use
persistent volumes for their own data. A NixOS system generation is not a
backup of either kind of data.

## Current setup

The live etcd cluster has three voters. CloudStack CSI is not configured, and
application storage requirements have not been fully inventoried. CloudStack
VM snapshots were selected as an initial approach, but a schedule and tested
restore procedure are not documented.

On 2026-12-31 the operator created a separate `k8s-storage-1` VM and
partitioned its new 32 GiB boot disk. The installer reported an ext4 root
filesystem and generated the hardware configuration. A repository bootstrap
target configures DHCP on `ens3`, key-only SSH from control-1 and the load
balancer over IPv4, and no IPv6 or NFS service. Its check and system build
passed on control-1. The operator installed it and observed after reboot that
the VM used `10.1.1.123`, mounted its ext4 root, and had SSH, firewall and
networkd active with the intended source-specific SSH rules. After deploying
the dedicated control-1 public key, the operator connected as `tom` from
control-1 and verified passwordless sudo. The operator reported reserving
the IPv4 address in CloudStack.

The operator selected a dedicated manually attached block volume for
Prometheus on worker-1 and a separate shared-storage VM for compatible
workloads. On 2026-12-31 the operator attached and formatted a new ext4
volume on the storage VM. The repository prepares a UUID-based mount at
`/srv/k8s-shared`. The operator applied it and observed the expected UUID
mounted as ext4. The mount is configured `nofail` so the VM can boot without
the disk; that failure scenario has not been tested. The operator also
formatted a separate 20 GiB ext4 disk on worker-1 for Prometheus, with UUID
`9fa5e1e2-0f21-4ebe-809a-dffcdc3d42ac`. The operator activated its mount
temporarily and then persistently; the running system and boot profile
matched, and the expected ext4 UUID was mounted at `/srv/prometheus`.
The `k8s-worker-1` target now prepares the previously deployed
`prometheus-storage-stage-k8s-worker-1` configuration, including a `nofail`
mount at `/srv/prometheus` and NFS client support. The earlier stage's focused
checks and system build passed on control-1. The operator verified the mounted
UUID and created `/srv/prometheus/data` on the disk for a future local PV.
Using a directory created only on the mounted disk, rather than the mount
point itself, can help prevent writes being redirected to the boot filesystem
if the disk is missing. Real disk-loss and recovery behavior remains untested.
Prometheus local TSDB storage must not use NFS; disk sizing, backups, access
controls and recovery remain to be established.

An opt-in [local-volume test fixture](../../../tests/prometheus-local-volume.yaml)
uses a separate `pv-safety-test` path on worker-1, a dedicated namespace and a
retained local PV. It is not included in Flux reconciliation. On 2026-12-31,
kubelet reported a failed mount while the test path was absent. After the
operator verified the disk UUID and created the test directory, the pod
became Ready and its marker was read from the expected ext4 disk. The operator
then removed the test pod, PVC, PV, namespace, marker and directory. This
simulates a missing path; it does not test real disk loss, boot-time recovery,
or safety after a mount disappears.

The [monitoring infrastructure](../../../platform/monitoring/infrastructure/monitoring.yaml)
defines a namespace, Helm repository and local PV in the infrastructure Flux
root. On 2026-12-31 Flux reported revision `d90089f` Ready, and the namespace,
repository and available PV were observed. The PV is reserved for a single
Prometheus claim on worker-1 and uses `Retain`. The operator separately created
the Grafana administrator Secret; its required keys were observed, without
recording their values in Git. Its backup and recovery remain to be established.
The [Helm release](../../../platform/monitoring/release/monitoring.yaml) stages kube-prometheus-stack
97.3.1 in the applications Flux root. On 2026-12-31 Flux reported revision
`ac33b4c` Ready; the release was suspended and no monitoring pods were
present. The chart uses ephemeral Grafana storage. No Discord or other alert
delivery is configured.
ClusterIP services are not a network isolation boundary for other cluster
workloads. Node-exporter mounts host filesystems read-only; its exposure and the
chart's compatibility require live verification before use. The 15-day and
16 GiB retention settings are starting limits, not guarantees of disk usage:
WAL and compaction need headroom.

Flux subsequently reported the monitoring Helm install successful. Prometheus,
Grafana and the node exporters were observed running, and the Prometheus claim
was bound to the intended PV. One query reported 18 of 30 scrape targets up;
the 12 down targets were remote kubelet endpoints timing out. A capture on
control-1 showed scrape connection attempts arriving from worker-1's node IP;
the configured kubelet firewall rules allow control-plane sources, so the
firewall is a likely blocker but has not been changed. The chart's default
kubelet scrape configuration skips TLS server verification and sends a bearer
token. Control-1's serving certificate verified against the cluster CA by DNS
name but not by IP; one unauthenticated metrics request returned HTTP 401.
On 2026-12-31 the first upgrade to disable kubelet scrapes failed during an
etcd timeout. API readiness reported failing etcd checks; etcd logs showed
multi-second read and apply delays and a slow disk sync. Control-1 reported
high recent I/O pressure, but the cause of the stalls remains unverified.
API readiness subsequently recovered without an etcd restart. After an
approved reset and retry, Helm reported upgrade success, the kubelet
ServiceMonitor was absent and Prometheus reported zero active kubelet targets
and 15 of 15 remaining targets healthy. Kubelet and container metrics remain
unavailable until verified TLS and connectivity are configured.
On 2027-01-01, all five kubelet serving certificates verified against the
cluster CA using their node hostnames from control-1. From the Prometheus pod
on worker-1, worker-2's kubelet port timed out; its firewall received SYNs
from worker-1's node address. A temporary worker-2 rule allowing that source
made the connection succeed; after removal it timed out again. The operator
confirmed that all three API servers could proxy health checks to all five
kubelets, and an administrator retrieved cAdvisor metric metadata for every
node through the API. Each API server reported a configured kubelet CA.
Prometheus was denied the tested node proxy request. These checks do not prove
Prometheus's API connection, all metric paths, or sustained scrape behavior.

The local HelmRelease now prepares kubelet, cAdvisor and probe scrapes through
the Kubernetes API instead of enabling the insecure direct ServiceMonitor.
It grants Prometheus `get` on `nodes/proxy`, which is not metrics-only and can
provide access to other kubelet APIs, potentially including command execution.
Kubernetes RBAC cannot constrain this permission to the metrics paths. This
change is not deployed or validated live. It can increase API-server traffic,
Prometheus resource consumption and disk usage; monitor those during rollout.
Separate approval is required before committing, pushing or deploying it.
Grafana's health endpoint reported its database healthy. On worker-1 the
expected ext4 UUID remained mounted at `/srv/prometheus`, and the data
directory contained `prometheus-db/wal` and `prometheus-db/chunks_head`,
using 44 MiB at inspection. Persistence across pod replacement or reboot
and restoration from backup remain untested.

The `k8s-storage-1` target now prepares the previously deployed
`nfs-stage-k8s-storage-1` configuration, including NFSv4 for the two worker
addresses, with `root_squash`, synchronous writes and a source-restricted
TCP 2049 firewall rule. The earlier stage's configuration checks and system
build passed on control-1. On 2026-12-31 the operator activated it temporarily, then
persistently switched to the same generation. The boot profile and running
generation matched, and NFS and SSH were active with the expected disk
mounted. NFSv3 was disabled and NFSv4.1 and 4.2 enabled. Its export and host
firewall listed the two worker addresses; a TCP connection attempt from
control-1 timed out. These checks do not prove complete access isolation.
The export uses the NFS `mountpoint` option and its server service is bound
to the data mount. On 2026-12-31, an
isolated VM test of the initial configuration passed for startup with a
missing simulated disk, stopping the mount, and restarting with the simulated
disk available. It did not test real disk loss, export reloads or client I/O.
The test logged repeated `nfsdcld` broken-pipe messages and the restarted
server fell back to legacy client tracking. A subsequent change links the
tracking daemon's lifecycle to the server. With that change the VM test
passed and reported `nfsdcld` tracking on both starts. It also logged
`nfsdctl: Error: Invalid argument`; the service started, but the cause is
unverified. The same warning appeared on the storage VM. An extended isolated
test passed NFSv4 writes from simulated
worker addresses, root squashing, and denial of a simulated non-worker by
both the firewall and export access list. Both real workers subsequently
mounted the share read-only using a temporarily fetched NFS utility and
unmounted it afterward. In a separate test, each worker wrote a marker and
read the other worker's marker after remounting. The operator removed the
test markers and directories. The former `nfs-client-stage-k8s-worker-1` and
`nfs-client-stage-k8s-worker-2` targets prepared NixOS NFS client support.
Their system builds and focused configuration checks passed on control-1.
The normal worker targets now include that support. The operator temporarily
activated both worker stages: kubelet and `rpcbind` were active on each, and their
system `mount` helpers mounted the share read-only. The operator then switched
both workers persistently to those same generations; their running systems
matched their boot profiles, and all nodes reported Ready afterward.
NixOS NFS support enables `rpcbind`, which was observed listening on all IPv4
and IPv6 addresses. TCP connections from control-1 to port 111 on both workers
timed out; UDP, IPv6 and other sources were not tested. The existing host
firewall remains in place, but complete reachability has not been tested.
Persistence across reboot, disk loss and recovery remain untested.
After the disk returns, server recovery may require an operator restart. NFS
Kubernetes volume provisioning, application ownership and production writable
directories are not yet configured or tested. Source addresses and `root_squash` do not
isolate untrusted workloads: clients can assert
non-root UIDs, and NFS is not encrypted by this configuration. The single
storage VM is a failure point, not a backup.

## Still to verify

Document and test recovery for etcd and any application data. If CSI is added,
verify its storage and snapshot behavior independently of VM snapshots.

See the [readiness worklist](../../../PRODUCTION_READINESS.md).
