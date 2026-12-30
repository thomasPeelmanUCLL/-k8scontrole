# Instances and control plane

## What this layer does

CloudStack VMs run NixOS and Kubernetes processes. The control plane manages
cluster state and scheduling; worker nodes run application workloads.

## Current setup

- `k8s-control-1` is the registered control-plane node; two registered workers
  run or can run workloads.
- Control-2 and control-3 are registered and Ready, with Cilium running.
  Their API, controller and scheduler services run.
- Three etcd voters store cluster state. Control-2 and control-3 participate in
  etcd and controller leader election, but API failover is not verified.
- The separate `k8s-lb-1` VM runs HAProxy for the API and the staged FRR router.
  HAProxy has all three API servers configured as backends.

The shared VM remains a failure point. The assignment's
node-failure experiment concerns application traffic; it does not by itself
prove that the API or router is highly available.

The previously deployed `api-active-k8s-control-2` and
`api-active-k8s-control-3` configurations retain their control-plane services.
The repository now exposes those configurations under the normal host names;
their Linux builds matched the deployed system paths on 2026-12-16.
On 2026-12-16, their kubelets and kube-proxies were active and their kubelet
proxy health checks from control-1 passed. Registration alone does not add an API to HAProxy or the Kubernetes Service.

The `api-ha-stage-k8s-lb-1` target was deployed and HAProxy reloaded with all
three backends while retaining FRR. The Kubernetes API Service lists all three
API endpoints. End-to-end API failover remains unverified.

An opt-in `gateway-http-stage-k8s-lb-1` target retains those API backends and
FRR while preparing a separate IPv6 HTTP frontend. It does not open the
firewall and has not been persistently deployed. A temporary test failed to
connect to port 80 and was rolled back to the baseline on 2026-12-26; one
load-balanced API readiness sample reported an etcd failure during the test.
The relationship is unverified. On 2026-12-27 three readiness samples passed
against each API and the load-balanced address; etcd was active on control-1.
These checks do not prove sustained health or determine the prior failure.
A later temporary retry served six local HTTP 200 responses and restored the
baseline; a concurrent load-balanced API monitor passed 90 samples.

## Configuration

The planned OPNsense L2 network is not yet reflected in these configurations.
Changing VM addresses or interfaces can affect API endpoints, etcd members,
certificates, firewall rules and BGP peers. Migrate only after reviewing those
dependencies and preparing rollback.

- [Host inventory](../../../cluster-vars.nix)
- [NixOS targets](../../../flake.nix)
- [API load balancer](../../../modules/router/load-balancer.nix)
