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
- The last observed global `kubeProxyReplacement` value was `false`. Each
  node reported replacement enabled via its per-node override, and all five
  were switched to kube-proxy-free configurations. The repository now
  requests global replacement, but Flux has not yet been verified applying
  it. A final cluster-wide check is pending.
- The direct API endpoint required for kube-proxy replacement was applied by
  Flux. All five agents reported healthy and showed `10.1.1.248:6443` in
  their environment before replacement was enabled. On 2026-12-17, worker-1
  host checks reached the IPv4 ingress ClusterIP and NodePort, and a worker-1
  pod resolved the Kubernetes Service and reached the ingress ClusterIP.
  Host and pod checks also reached the IPv6 ingress ClusterIP. Broader Service
  connectivity remains to be tested.
- A label-selected per-node replacement override is deployed. On 2026-12-17,
  worker-1 was labeled and its Cilium agent recreated; the new pod became
  Ready and reported replacement enabled on `ens3`. The
  temporary NixOS target to disable worker-1's kube-proxy and its checks built
  successfully. The target was switched on worker-1, stopping kube-proxy and
  restarting certmgr. Afterward kube-proxy was absent and inactive, kubelet and
  certmgr were active, and host IPv4 NodePort and IPv6 ClusterIP checks passed.
  A worker-1 pod also passed DNS and IPv4/IPv6 ingress ClusterIP checks before
  rule cleanup. The temporary target was removed, and the normal worker-1
  target built to the same path as its running system.
- The normal worker-2 target is configured to disable kube-proxy. Its build
  and assertions passed on 2026-12-17; dry activation would stop kube-proxy
  and restart certmgr. Worker-2 was labeled and its new Cilium pod reported
  replacement enabled. Its initially unreachable health daemon recovered,
  and both BGP peers established. The target was switched, kube-proxy cleanup
  succeeded, and host IPv4 NodePort and IPv6 ClusterIP checks returned 200.
  A worker-2 pod passed DNS and IPv4/IPv6 ClusterIP checks; kubectl reported
  an attach timeout and fell back to logs. External-path validation is pending.
- The normal control-1 target is configured to disable kube-proxy. Its build
  and relevant assertions passed; dry activation would stop kube-proxy and
  restart certmgr. Control-1 was labeled and its Cilium pod deleted; the
  immediate readiness wait found no replacement pod yet. Its new agent then
  became Ready, reported replacement enabled and both BGP peers established,
  but initially warned that its health daemon was unreachable. Health then
  recovered; the target was switched and kube-proxy cleanup succeeded. The
  control-plane services were active and the API readiness check passed.
- Normal targets for control-2 and control-3 are configured to disable
  kube-proxy. Both targets and their relevant checks built successfully;
  control-2's dry activation showed kube-proxy stopping and certmgr restarting.
  Control-2 was labeled and its new agent reported replacement enabled and
  BGP peers established; its initially disabled health probe later recovered.
  Control-2 was switched and cleaned up; its control-plane services were
  active and its local API readiness check passed. Control-3 was subsequently
  switched and cleaned up, with its control-plane services active and local
  API readiness check passing.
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
