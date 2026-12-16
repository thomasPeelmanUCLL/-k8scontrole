# Instances and control plane

## What this layer does

CloudStack VMs run NixOS and Kubernetes processes. The control plane manages
cluster state and scheduling; worker nodes run application workloads.

## Current setup

- `k8s-control-1` is the registered control-plane node; two registered workers
  run or can run workloads.
- Control-2 is registered and Ready, with Cilium running. Control-3 has staged
  API, controller and scheduler services but is not a registered node.
  Neither secondary API is an HAProxy backend.
- Three etcd voters store cluster state. Control-2 and control-3 participate in
  etcd and controller leader election, but API failover is not verified.
- The separate `k8s-lb-1` VM runs HAProxy for the API and the staged FRR router.
  HAProxy currently forwards API traffic only to control-1.

The shared VM and the single API backend remain failure points. The assignment's
node-failure experiment concerns application traffic; it does not by itself
prove that the API or router is highly available.

The `node-stage-k8s-control-2` target is deployed and retains its staged
control-plane services. On 2026-12-16, its kubelet and kube-proxy were active,
but control-1 could not resolve its hostname for kubelet proxy access. A
repository change adds the missing hostname mappings; it still needs deployment
and verification. Registration alone does not add the API to HAProxy or the
Kubernetes Service.

## Configuration

- [Host inventory](../../../cluster-vars.nix)
- [NixOS targets](../../../flake.nix)
- [API load balancer](../../../modules/load-balancer.nix)
