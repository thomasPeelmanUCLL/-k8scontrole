# Target architecture

This document describes the intended end product, not the current deployment.
See the [README](../README.md) for the current state and
[production-readiness worklist](../PRODUCTION_READINESS.md) for remaining risks.

## Goal

Build a Git-managed Kubernetes platform on CloudStack with a shared,
multi-tenant edge. Applications remain reachable through a Kubernetes Gateway
when a traffic-serving node fails, with the interruption measured and reported.

## Intended traffic paths

```text
Internet client
    |
    v
one public IPv4 -> OPNsense NAT and firewall
    |
    v
private Gateway Service IP -> FRR VM -> Kubernetes nodes
                                            |
                                            v
                                shared Gateway -> applications

Private test machine -> OPNsense or an explicit route -> FRR VM -> Kubernetes nodes

Kubernetes API clients -> HAProxy on the FRR VM -> control-plane API servers
```

These are intended paths, not verified routes. OPNsense and the L2 network
are planned, not deployed or configured here. Confirm whether the public IPv4
is assigned directly or forwarded upstream, and design separate TCP and UDP
rules. Nginx Proxy Manager is the current HTTP/HTTPS edge; its future role
is undecided. IPv6 addressing and upstream routing are not yet known. The
Kubernetes API path is separate from the application Gateway.

## Components

- **GitOps:** Flux manages cluster components and applications. The lecturer
  approved Flux instead of Argo CD. A clean rebuild from Git must be documented
  and demonstrated with one command, including an appropriate bootstrap for
  credentials. Confirm the GitHub classroom repository requirement.
- **Networking:** Cilium provides the CNI and replaces kube-proxy. The current
  Kubernetes and Cilium version combination must be validated.
- **Router:** FRR runs outside Kubernetes on the existing HAProxy VM, using
  router ASN `64512`. Every registered Kubernetes node peers with it using ASN
  `64513`. Sharing the VM is an accepted single point of failure. Retaining
  this router behind OPNsense is the initial candidate; FRR on OPNsense is
  an alternative that requires a separate compatibility and ECMP decision.
- **Service addresses:** Cilium allocates Kubernetes `LoadBalancer` addresses
  from approved, non-overlapping pools and advertises them over BGP. IPv4
  addresses may be private; IPv6 is also desired where an approved routed range
  is available. These are service addresses, not the VM's own addresses.
- **Routing:** FRR accepts only intended advertisements and installs
  equal-cost routes to eligible nodes. OPNsense must route the Service pool
  to FRR, permit forwarding and provide a working return path; upstream and
  L2 network policies also apply. Allocation or BGP peering alone does not
  establish that path.
- **Gateway:** a shared Gateway API implementation runs in a platform-owned
  namespace. Only explicitly allowed application namespaces can attach routes.
  It must support the required HTTP, TCP and UDP routes; choose and validate
  the implementation against those requirements.
- **Certificates:** cert-manager automatically issues and renews HTTPS
  certificates. The issuer, DNS ownership and challenge method remain to be
  selected and tested.
- **Cross-namespace access:** at least one route uses a `ReferenceGrant` in
  the referenced resource's namespace, with the reason documented.

The current FRR baseline denies all routes and starts bgpd with `-n`. A later
temporary test nonetheless installed a BGP route in the kernel. Do not rely
on `-n` as a safety barrier until that behavior is understood. Allowing routes
is a separate, controlled step after the address ranges and traffic path are
verified.

## Evidence of completion

- Check BGP sessions and ECMP routes on FRR, and reach services from a machine
  outside Kubernetes over the intended network paths.
- Migrate an existing Ingress application to the Gateway while a continuous
  load test records requests, demonstrating zero downtime.
- Power off a node receiving traffic; measure route withdrawal time and failed
  requests, tune the configuration, then repeat the measurement.
- Keep measurements and failure experiments reproducible with scripts in the
  repository, and document results, decisions, alternatives, issues and AI use.
- Record architecture decisions for Cilium BGP versus MetalLB, the BGP versus
  Layer 2 choice, and the Gateway implementation.

BFD and additional routing or rate-limiting features are optional extensions,
not prerequisites for the minimum assignment.
