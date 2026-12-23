# Application edge and Gateway

## What this layer does

The application edge receives client traffic and chooses an application
backend. DNS maps names to entry points; an ingress or Gateway handles the
appropriate protocol and routes traffic to Kubernetes Services.

## Current setup

The documented current path is:

```text
Client -> CloudStack public entry -> Nginx Proxy Manager
       -> ingress-ngINX NodePort -> Kubernetes Service -> application
```

Nginx Proxy Manager is outside this repository. Ingress NGINX uses NodePorts
`31644` for HTTP and `31079` for HTTPS. The existing Headlamp Ingress and
application configuration are managed through Flux.

The repository configures Cilium's Gateway controller and a shared `shared`
Gateway in `platform-gateway`. Its HTTP, TCP and UDP listeners allow routes
only from namespaces labeled `platform.example.org/gateway-access=allowed`.
Only platform administrators should be able to apply that label; namespace
RBAC must enforce this. On 2026-12-17, the Gateway and its three listeners
were accepted but not programmed while awaiting an address. Traffic remains
unverified through a LoadBalancer address. TCP and UDP ports `8080` and `5353`
are initial test ports, not a final allocation.
The Gateway's LoadBalancer address will remain unavailable until an approved
pool is configured. The existing ingress path is unchanged.

The optional [Gateway demo](../../../tests/gateway-demo/) is not applied by
Flux. It includes HTTP, TCP and UDP routes and a ReferenceGrant in the
backend namespace. The grant permits only HTTPRoutes from `gateway-demo` to
reference its `web` Service; a cross-namespace backend reference is otherwise
not permitted. Route attachment to the Gateway is authorized separately by
the Gateway's namespace selector. Apply the demo only for testing and remove
it afterward; it exposes test endpoints if the Gateway later becomes reachable.
The DNS demo grants `NET_BIND_SERVICE` because the CoreDNS image has that
file capability; without it the container failed to start. A live Deployment
patch with this capability rolled out successfully on 2026-12-17. All three
demo routes reported Accepted and ResolvedRefs. A TCP NodePort request from
control-1 reached nginx, but HTTP NodePort requests from control-1 and a pod
timed out. Hubble showed the HTTP proxy's SYN reaching nginx and nginx's
SYN-ACK being forwarded back. A packet capture on control-1 showed repeated
SYN-ACKs looping between `cilium_host` and `cilium_net`. After deploying the
IPv4 reverse-path-filter exception, local Gateway NodePort requests returned
HTTP 200 on four nodes, while worker-1 returned 503 with a same-node backend.
After deploying the local-pod exception on worker-1, its HTTP request also
returned 200. The operator reported switching the remaining nodes; local
IPv4 and IPv6 Gateway NodePort requests then returned HTTP 200 on all five
nodes. These local requests do not verify IPv6 proxy-to-backend traffic.
An external IPv6 NodePort request reached control-1 after IPv6 was enabled
on the client, but HTTP timed out. A temporary reverse-path-filter exception
for that client's TCP traffic restored HTTP 200; a narrower exception requiring
the Cilium proxy mark and a transparent socket also worked. Both temporary
rules were removed. A temporary mark-free reverse-path check also restored
HTTP 200. After deploying a generalized version on control-1, the external
IPv6 NodePort request returned HTTP 200. The operator reported switching the
other nodes; external IPv6 NodePort requests then returned HTTP 200 on all
five nodes. The LoadBalancer path remains unverified.
A simpler reverse-path configuration was tested temporarily with IPv4 and
IPv6 HTTP traffic, including an IPv6 backend and an external IPv6 client.
It is configured in the repository but not yet deployed persistently; see
the [Kubernetes networking layer](../kubernetes-network/README.md).
A UDP NodePort DNS query from control-1 reached the demo CoreDNS backend and
returned `NOERROR`. A route in an unlabeled temporary namespace was rejected with
`NotAllowedByListeners`; enforcement of label ownership by RBAC remains
unverified.

## Intended change

Verify Cilium's implementation with HTTP, TCP and UDP traffic, namespace
restrictions, HTTPS and cross-namespace references. Cilium 1.20 documents
support for these route types and ReferenceGrant; the running cluster must
still demonstrate them.

The Gateway's LoadBalancer IP and path through FRR are not configured. A
planned OPNsense gateway could forward ports on the single public IPv4 to a
private Gateway Service IP via FRR. Its WAN attachment, firewall rules and
TCP/UDP paths are not configured or verified. Nginx Proxy Manager remains the
current HTTP/HTTPS edge; its future role is undecided. Prove an existing
Ingress migration has zero downtime with a continuous load test.

See [Ingress NGINX](../../../infrastructure/ingress-nginx/helmrelease.yaml)
and [application resources](../../../apps/kustomization.yaml).
