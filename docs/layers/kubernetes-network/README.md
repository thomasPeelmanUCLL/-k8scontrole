# Kubernetes networking

## What this layer does

Cilium connects pods across nodes. Kubernetes Services provide stable virtual
addresses for groups of pods, and CoreDNS resolves service names. A Service's
internal ClusterIP is different from a node's CloudStack address.

## Current setup

- The repository configures Cilium `1.21.0-pre.5` with a 20-minute
  Helm upgrade timeout. Inline HelmRelease values retain iptables
  masquerading, leave Kubernetes ClusterNetworkPolicy support disabled, and
  disable the new HostPort conflict check rather than adopting the
  pre-release chart's defaults. An agent was observed using iptables
  masquerading before the upgrade. Helm reported the upgrade successful and
  all five pre-release agents reported OK, but comprehensive networking
  validation remains outstanding.
- On 2027-01-01, the operator removed the leftover `tigera-operator`
  namespace after listing its namespaced resources: only the default CA
  ConfigMap, default ServiceAccount and an operator Lease last renewed on
  2026-12-14 were found. The namespace was subsequently absent and the
  Cilium DaemonSet reported 5/5 Ready. This does not verify all cluster
  networking or rule out other Calico remnants.
- Cilium uses a VXLAN overlay on UDP `8473` and allocates pod addresses from
  `10.245.0.0/16` and `fd73:7ab4:1c90:300::/56`.
- [Cilium's firewall requirements](https://docs.cilium.io/en/v1.20/operations/system_requirements/#firewall-rules)
  call for the VXLAN port between nodes and TCP `4240` for health checks.
  The documented VXLAN default is UDP `8472`; this cluster explicitly uses
  `8473`. The NixOS configuration permits both configured ports from known
  node addresses on the node interface. ICMP health checks are optional.
  Other listed ports depend on enabled features and consumers; listing a
  port in Cilium's requirements does not by itself mean it must be publicly
  opened.
- [Cilium's Gateway documentation](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/#prerequisites)
  describes transparent proxy redirection using iptables and kernel modules
  by default. Allowing VXLAN or a Gateway port does not replace the separate
  NixOS reverse-path check. The documentation does not prescribe the local
  exceptions below; they are based on the observed traffic tests.
- The repository now replaces the deployed proxy exceptions with one IPv4 and
  one IPv6 loose reverse-path check for Cilium proxy-marked traffic, without
  including the mark in the lookup. These rules apply regardless of interface,
  protocol, address or transparent-socket match; if the check fails, traffic
  continues to the normal mark-aware filter. Unlike the prior pod-interface
  exceptions, they require a successful mark-free source-route check. The
  replacement was tested temporarily as described below and deployed
  persistently on all five Kubernetes nodes. On control-1, control-2, and
  control-3, the rules were present after activation and local Gateway HTTP
  requests returned 200. UDP proxy-marked traffic remains unverified.
- The NixOS firewall uses loose reverse-path filtering. On 2026-12-17,
  Cilium Gateway HTTP replies on control-1 were dropped by that filter after
  Cilium marked them for its transparent proxy. A temporary exception for
  the demo connection restored HTTP. IPv4 and IPv6 exceptions for marked
  transparent-socket traffic were deployed for traffic arriving on
  `cilium_host` to the Cilium pod ranges. The IPv4 rule was deployed on
  control-1 and a Gateway HTTP NodePort request returned 200. The operator
  reported switching the other nodes; local Gateway HTTP requests returned
  200 on all but worker-1, which returned 503 when the backend was on the
  same node. After deploying an additional exception for marked transparent
  proxy traffic from pod interfaces, worker-1 returned HTTP 200. The operator
  reported switching the remaining nodes, and local IPv4 and IPv6 Gateway
  NodePort HTTP requests then returned 200 on all five nodes. At that point,
  the other nodes' live rules and IPv6 proxy-to-backend behavior were
  unverified; an IPv6 NodePort request does not establish that the backend
  connection used IPv6.
  Other traffic remains subject to reverse-path filtering.
- With the demo backend on worker-1, a temporary mark-free loose source check
  for IPv4 proxy traffic arriving on control-1's `cilium_host` matched four
  packets and the local Gateway HTTP request returned 200. The existing
  exception remained in place, so this alone does not prove that the check
  covers every packet or other flows. On worker-1, the corresponding
  same-node test also returned 200; its mark-free rule matched four packets
  and the existing exception's counter did not increase. Both temporary
  rules were removed. The demo `web` Service and its EndpointSlice were
  observed to be IPv4-only, so these tests did not exercise IPv6 backend
  replies. Kubernetes documents that Services default to a
  [single address family](https://kubernetes.io/docs/concepts/services-networking/dual-stack/#services)
  unless configured otherwise. A temporary IPv6-only Service and HTTPRoute
  selected the demo pod's IPv6 address, but the Gateway returned 503 and a
  direct connection failed. The demo nginx configuration listened only on
  IPv4. A separate IPv6-listening test pod on worker-1 then returned HTTP 200
  through the Gateway from control-1 and worker-1. Temporary mark-free checks
  on `cilium_host` and `lxc+`, respectively, each matched three packets; the
  existing IPv6 exceptions did not increase during those tests. The checks
  were removed; other protocols have not been verified by these HTTP tests.
- A cross-node IPv4 UDP Gateway DNS query returned `NOERROR`, but neither the temporary
  mark-free UDP rule nor the existing exception matched it, so it did not
  validate UDP proxy behavior. The temporary IPv6 test Service, HTTPRoute and
  pod were removed.
- On control-1, a temporary interface-independent loose reverse-path check
  for packets with Cilium's proxy mark was inserted for each address family.
  Local IPv4 and IPv6 Gateway HTTP requests both returned 200. The new rules'
  counters increased by 14 and six packets, respectively; the existing
  exceptions' counters did not increase. The previous exceptions remained in
  place as fallbacks. These local requests did not establish IPv6 backend
  traffic or external client behavior, and unrelated traffic may also have
  contributed to the counters. The temporary rules were removed. A subsequent
  external IPv6 request from Windows failed to connect while the generic
  IPv6 rule was temporarily present; neither it nor the existing exceptions
  recorded packets. This attempt did not validate the external path, and the
  failure has not been diagnosed. A subsequent Windows connection attempt
  also failed, with no matching TCP packets observed in a control-1 `ens3`
  capture; the cause remains unverified. On 2026-12-23, the Windows request
  returned HTTP 200 with the deployed rules. With the interface-independent
  IPv6 proxy-mark check temporarily inserted, another request returned 200;
  that check matched four packets while the existing exception counters did
  not increase. The deployed exceptions remained as fallbacks. This does
  not validate other protocols or prove that the exceptions can be removed.
  A same-node IPv4 HTTP test on worker-1 also returned 200; its temporary
  interface-independent check matched ten packets and the existing exception
  counters did not increase. A temporary IPv6-only Service selected an
  IPv6-listening test pod on worker-1. Requests through control-1 and worker-1
  both returned HTTP 200; each temporary IPv6 check matched three packets,
  while the existing exception counters did not increase. The test pod,
  Service and route were deleted. These checks do not establish coverage for
  untested traffic.
- On 2026-12-23, worker-1's two IPv4 proxy exceptions were temporarily
  removed and replaced with the interface-independent mark-free check.
  A same-node Gateway HTTP request returned 200 and the replacement matched
  ten packets. The operator's output showed the original rules restored
  afterward; a systemd timer was scheduled as a rollback safeguard. The
  same IPv4 replacement was then tested on control-1 with the backend on
  worker-1: the HTTP request returned 200, the replacement matched ten
  packets, and the original rules were restored. On control-1 the three
  IPv6 exceptions were then temporarily replaced: a local IPv4 request to
  the IPv6-only backend and an external IPv6 request to that backend both
  returned HTTP 200. The replacement counter increased by three and then
  seven packets, respectively, and the original rules were restored. The
  same IPv6 replacement on worker-1 returned HTTP 200 for a same-node
  IPv6 backend request; the replacement matched three packets and the
  original rules were restored. The temporary IPv6 test resources were
  deleted afterward.
- On 2026-12-23, a cross-node Gateway TCPRoute request returned HTTP 200
  and a UDPRoute DNS query returned `NOERROR`. With the generic IPv4 check
  temporarily present, neither its counter nor the existing exception
  counters increased during these requests. These successes therefore do not
  demonstrate the candidate's behavior for TCPRoute or UDPRoute proxy traffic.
- An external IPv6 HTTP request to control-1 timed out until a temporary
  reverse-path-filter exception for the client's TCP traffic was added.
  A narrower exception requiring the Cilium proxy mark and a transparent
  socket also restored HTTP 200. Both exceptions were temporary. A temporary
  rule that instead checks the source route without the mark matched four
  packets and also returned HTTP 200. A version of that mark-free loose check
  for IPv6 TCP arriving on the node interface was configured without
  restricting client addresses or ports. If the check fails, traffic continues
  through the normal mark-aware filter. The rule was deployed on control-1
  and an external IPv6 NodePort request returned HTTP 200. The operator
  reported switching the other nodes; external IPv6 NodePort requests then
  returned HTTP 200 on all five nodes.
  The pinned [NixOS firewall implementation](https://github.com/NixOS/nixpkgs/blob/ff8c1669a92f2e940794464130164ea73ed8c9a6/nixos/modules/services/networking/firewall-iptables.nix)
  uses `rpfilter --validmark`; the
  [rpfilter documentation](https://android.googlesource.com/platform/external/iptables/+/refs/heads/main/extensions/libxt_rpfilter.man)
  explains that this includes the packet mark in the reverse lookup.
  [Cilium documents](https://docs.cilium.io/en/v1.20/operations/system_requirements/#routing-tables)
  routing table `2004` for traffic to the proxy. The interaction with that
  table is a suspected cause, not proven by this test.
- Linux has distinct reverse-path checks: the IPv4 kernel `rp_filter` sysctl
  and the iptables `rpfilter` match. The
  [Linux sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html)
  describes excluding the firewall mark from the kernel reverse lookup for
  asymmetric routing and transparent proxies. The separate iptables match
  explicitly includes the mark when `--validmark` is set; changing the
  sysctl alone does not remove that match or its option. A
  [Cilium issue](https://github.com/cilium/cilium/issues/48706) reports a
  similar proxy-mark interaction with the IPv4 `src_valid_mark` sysctl, but
  that is not proof of the same kernel drop mechanism here. The observed
  IPv4 and IPv6 drops were in the NixOS iptables chain.
- The configured Service ranges are `10.96.0.0/16` and
  `fd73:7ab4:1c90:200::/112`; the API Service was observed as IPv4-only.
- On 2026-12-17, Flux reconciled global `kubeProxyReplacement: true` and
  `cilium-config` showed `kube-proxy-replacement: true`. All five nodes were
  Ready, all Cilium agents reported replacement enabled and 5/5 cluster
  health, and the DaemonSet reported a successful rollout. Worker-1 was
  already without the replacement label when its agent was recreated; that
  agent still reported replacement enabled and recovered to 5/5 health.
  The other four agents have not been retested without the override.
- The direct API endpoint required for kube-proxy replacement was applied by
  Flux. All five agents reported healthy and showed `10.1.1.248:6443` in
  their environment before replacement was enabled. On 2026-12-17, worker-1
  host checks reached the IPv4 ingress ClusterIP and NodePort, and a worker-1
  pod resolved the Kubernetes Service and reached the ingress ClusterIP.
  Host and pod checks also reached the IPv6 ingress ClusterIP. Broader Service
  connectivity remains to be tested.
- A label-selected per-node replacement override was observed deployed; the
  repository no longer includes it, but its removal is not yet verified in
  the cluster. On 2026-12-17,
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
- On 2026-12-17, Flux reported the Gateway API v1.6.3 CRDs and Cilium Helm
  upgrade applied, and `cilium-config` showed Gateway API enabled. Agent
  restarts and Gateway traffic are not yet verified. See the
  [application edge](../application-edge/README.md).

Basic dual-stack pod connectivity was tested; full policy, MTU and application
connectivity are not yet proven.

## Intended change

The Cilium HelmRelease is configured for 1.20.6 as the first stage of a
planned upgrade to 1.21.0-pre.5. This change has not yet been verified on the
live cluster. Check networking and BGP after the stable upgrade before
proceeding to the pre-release; the Gateway namespace-label revocation issue
remains unresolved.

Validate version compatibility and replacement on the remaining nodes
without the per-node override. Cilium will later allocate LoadBalancer
service IPs from separately approved pools; those IPs are not the same as
the pod pools or CloudStack VM addresses. The planned
OPNsense LAN and Service pools must not overlap each other or the existing
node, pod or ClusterIP networks. Addressing and routing are not selected yet.

See [Cilium values](../../../infrastructure/cilium/values.yaml),
[cluster addresses](../../../cluster-vars.nix) and
[CoreDNS](../../../infrastructure/coredns.yaml).
