# Cilium migration

## Status

This is a staged migration on `feat/cilium-migration`. The active cluster and
Flux resources still use Calico. `infrastructure/cilium-migration/` is not
referenced by the active infrastructure Kustomization. Its Helm release is
draft-only. The `nixosConfigurations.cilium-stage-<host>` Flake targets retain
Calico and add source-restricted UDP 8473 rules; they do not install Cilium.
The per-node takeover config is separate and must be applied only after the
Cilium CRD is installed.

## Current network

- Kubernetes: 1.36.3.
- Calico: 3.33.1, dual-stack, VXLAN on UDP 4789.
- Calico pod ranges: IPv4 `10.244.0.0/16`, IPv6
  `fd73:7ab4:1c90:100::/56`.
- Service ranges: IPv4 `10.96.0.0/16`, IPv6
  `fd73:7ab4:1c90:200::/112`.
- Containerd CNI paths: `/var/lib/cni/bin` and `/var/lib/cni/net.d`.
- Draft Cilium pod ranges: IPv4 `10.245.0.0/16`, IPv6
  `fd73:7ab4:1c90:300::/56`; these are candidates and must be checked against
  external routes before the migration overlay is enabled.
- Draft Cilium VXLAN tunnel: UDP 8473. The CloudStack instance network is
  reported to allow this traffic; staged NixOS rules restrict it to node peers.
- CloudStack reports one guest network: IPv4 `10.1.1.0/24` and IPv6
  `2001:6a8:2880:1483::/64`. Control 1's route table showed only these
  connected networks and default routes; the candidate pod ranges do not
  overlap the guest CIDRs.
- From control 1, 1500-byte IPv4 and IPv6 path-MTU probes to both workers
  succeeded. VXLAN adds 50 bytes of encapsulation overhead, so verify the
  resulting pod MTU during runtime validation; the draft leaves Cilium's MTU
  at its auto-detected default.
- Candidate pool checks also found no overlap with the repository's existing
  pod or Service CIDRs. Check other routed networks before activation.
- The cluster has one control plane and two workers; there is no separate
  migration-test cluster.

## Gates before creating an activatable Cilium release

1. Confirm the candidate pod ranges do not overlap any additional routed
   networks beyond the CloudStack guest network already checked.
2. The 1500-byte path-MTU probes passed from control 1 to both workers. Verify
   pod MTU and cross-node traffic after Cilium starts.
3. Determine whether the CloudStack network offers a private load balancer/VIP,
   permits guest ARP/NDP announcements, or provides a BGP peer. Do not assume
   that a Cilium `LoadBalancer` IP is reachable merely because Cilium allocates
   it.
4. Review workload replicas, disruption budgets, storage, and recovery access;
   the only available environment is the current cluster.
5. Validate the exact dual-stack Calico-to-Cilium migration configuration.
   Cilium's migration guide recommends a trial migration and notes that an
   existing NetworkPolicy provider is not a tested migration case.

## Migration sequence

1. Apply the `cilium-stage-<host>` NixOS target to one node at a time to allow
   UDP 8473 from the known node peers. It retains Calico; verify node and
   Calico health after each host.
2. Install Cilium in secondary mode with the distinct pod range and overlay.
   Keep Calico installed, keep kube-proxy replacement and service VIP
   advertisement as separate later changes, and use per-node CNI configuration.
3. During a maintenance window, migrate one worker at a time. Verify node
   readiness, cross-overlay connectivity, IPv4/IPv6 DNS and Services, ingress,
   egress, and workload health before proceeding. Migrate the control plane
   last.
4. Remove Calico only after all nodes and pods are confirmed on Cilium. Restore
   any required network-policy behavior as a separate change.
5. Design the stable private API endpoint, HA PKI, and three-member etcd
   topology before activating control planes 2 and 3. Keep this endpoint
   independent of Cilium's service-LB feature.
6. Add workload `LoadBalancer` services only after confirming the CloudStack
   network path. Use provider LB/VIP where available; evaluate Cilium L2 or BGP
   only when their network prerequisites are verified.

## Worker 1 firewall-only stage

The feature branch is local and has uncommitted changes. Make its files
available to the worker before running these commands; do not switch the host
from an older checkout.

On `k8s-worker-1` (`10.1.1.71`), from the repository root:

```sh
sudo nixos-rebuild dry-activate --flake .#cilium-stage-k8s-worker-1
sudo nixos-rebuild switch --flake .#cilium-stage-k8s-worker-1
sudo iptables -S nixos-fw | grep -F -- '--dport 8473'
sudo ip6tables -S nixos-fw | grep -F -- '--dport 8473'
```

This only adds source-restricted UDP 8473 firewall rules; Calico remains the
CNI. From control 1, verify the worker stays Ready and Calico pods remain
healthy before staging another node. If the firewall change causes trouble,
the Calico-only configuration can be restored on worker 1 with:

```sh
sudo nixos-rebuild switch --flake .#k8s-worker-1
```

Do not install the Cilium HelmRelease or apply the per-node takeover config as
part of this firewall-only step.

No cluster-side resources should be applied until the gates above are resolved.
