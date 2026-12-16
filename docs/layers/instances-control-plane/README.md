# Instances and control plane

## What this layer does

CloudStack VMs run NixOS and Kubernetes processes. The control plane manages
cluster state and scheduling; worker nodes run application workloads.

## Current setup

- `k8s-control-1` is the registered control-plane node; two registered workers
  run or can run workloads.
- Control-2 and control-3 are registered and Ready, with Cilium running.
  Their API, controller and scheduler services run, but neither secondary API
  is an HAProxy backend.
- Three etcd voters store cluster state. Control-2 and control-3 participate in
  etcd and controller leader election, but API failover is not verified.
- The separate `k8s-lb-1` VM runs HAProxy for the API and the staged FRR router.
  HAProxy currently forwards API traffic only to control-1.

The shared VM and the single API backend remain failure points. The assignment's
node-failure experiment concerns application traffic; it does not by itself
prove that the API or router is highly available.

The `node-stage-k8s-control-2` target is deployed and retains its staged
control-plane services; the equivalent control-3 target is also deployed.
On 2026-12-16, their kubelets and kube-proxies were active and their kubelet
proxy health checks from control-1 passed. Registration alone does not add an
API to HAProxy or the Kubernetes Service.

The planned `api-ha-stage-k8s-lb-1` target adds both secondary API backends
while retaining the FRR stage. It has not yet been built or deployed.

## Configuration

- [Host inventory](../../../cluster-vars.nix)
- [NixOS targets](../../../flake.nix)
- [API load balancer](../../../modules/load-balancer.nix)
