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

## Still to verify

Document and test recovery for etcd and any application data. If CSI is added,
verify its storage and snapshot behavior independently of VM snapshots.

See the [readiness worklist](../../../PRODUCTION_READINESS.md).
