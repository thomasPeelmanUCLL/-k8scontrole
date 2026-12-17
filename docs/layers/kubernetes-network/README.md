# Kubernetes networking

## What this layer does

Cilium connects pods across nodes. Kubernetes Services provide stable virtual
addresses for groups of pods, and CoreDNS resolves service names. A Service's
internal ClusterIP is different from a node's CloudStack address.

## Current setup

- Cilium uses a VXLAN overlay on UDP `8473` and allocates pod addresses from
  `10.245.0.0/16` and `fd73:7ab4:1c90:300::/56`.
- The configured Service ranges are `10.96.0.0/16` and
  `fd73:7ab4:1c90:200::/112`; the API Service was observed as IPv4-only.
- kube-proxy remains in use: Cilium's `kubeProxyReplacement` is `false`.
- The direct API endpoint required for kube-proxy replacement was applied by
  Flux. All five agents reported healthy and showed `10.1.1.248:6443` in
  their environment; replacement is still disabled. Full Service connectivity
  after the rollout remains to be tested.
- A label-selected per-node replacement override is deployed but inactive.
  No nodes had its activation label at the last check; adding that label and
  restarting the Cilium agent would activate it. A temporary NixOS target to
  disable worker-1's kube-proxy is prepared, not built or deployed.
- Flux applied the Cilium BGP setting. The operator was restarted and BGP
  CRDs appeared; worker-2's agent was restarted and recovered after initially
  waiting for those CRDs. All five agents now report healthy with their BGP
  controllers started. IPv4 and IPv6 BGP sessions are established with FRR;
  no BGP advertisements are configured.
- CoreDNS is managed by Flux. Ingress NGINX currently exposes HTTP and HTTPS
  using NodePorts, not a Cilium-advertised LoadBalancer address.

Basic dual-stack pod connectivity was tested; full policy, MTU and application
connectivity are not yet proven.

## Intended change

Validate version compatibility and replace kube-proxy safely. Cilium will
later allocate LoadBalancer service IPs from separately approved pools; those
IPs are not the same as the pod pools or CloudStack VM addresses. The planned
OPNsense LAN and Service pools must not overlap each other or the existing
node, pod or ClusterIP networks. Addressing and routing are not selected yet.

See [Cilium values](../../../infrastructure/cilium-migration/values.yaml),
[cluster addresses](../../../cluster-vars.nix) and
[CoreDNS](../../../infrastructure/coredns.yaml).
