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
target prepares DHCP on `ens3`, key-only SSH from control-1 and the load
balancer over IPv4, and no IPv6 or NFS service. It has not been installed or
validated on the VM. The installer used `10.1.1.123`, and the operator
reported reserving that address in CloudStack; persistence after reboot is
not yet verified.

The operator selected a dedicated manually attached block volume for
Prometheus on worker-1 and a separate shared-storage VM for compatible
workloads. Neither data volume nor NFS is configured. Prometheus local TSDB
storage must not use NFS; disk sizing, backups, access controls and recovery
remain to be established.

## Still to verify

Document and test recovery for etcd and any application data. If CSI is added,
verify its storage and snapshot behavior independently of VM snapshots.

See the [readiness worklist](../../../PRODUCTION_READINESS.md).
