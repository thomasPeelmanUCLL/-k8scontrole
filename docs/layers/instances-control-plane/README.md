# Instances and control plane

## What this layer does

CloudStack VMs run NixOS and Kubernetes processes. The control plane manages
cluster state and scheduling; worker nodes run application workloads.

## Current setup

- `k8s-control-1` is the registered control-plane node; two registered workers
  run or can run workloads.
- Control-2 and control-3 have staged API servers, controllers and schedulers,
  but are not registered Kubernetes nodes or HAProxy API backends.
- Three etcd voters store cluster state. Control-2 and control-3 participate in
  etcd and controller leader election, but API failover is not verified.
- The separate `k8s-lb-1` VM runs HAProxy for the API and the staged FRR router.
  HAProxy currently forwards API traffic only to control-1.

The shared VM and the single API backend remain failure points. The assignment's
node-failure experiment concerns application traffic; it does not by itself
prove that the API or router is highly available.

The repository includes a planned `node-stage-k8s-control-2` target to enable
the control-2 kubelet and kube-proxy while retaining its current staged
control-plane services. It has not yet been built or deployed. Registration
alone does not add its API to HAProxy or the Kubernetes Service.

## Configuration

- [Host inventory](../../../cluster-vars.nix)
- [NixOS targets](../../../flake.nix)
- [API load balancer](../../../modules/load-balancer.nix)
