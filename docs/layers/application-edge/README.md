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

## Intended change

Use a shared Gateway in a platform namespace with explicitly permitted
application namespaces. Select an implementation that supports the required
HTTP, TCP and UDP routes, HTTPS and cross-namespace references. A
`ReferenceGrant` must authorize at least one cross-namespace reference.

The Gateway's LoadBalancer IP and path through FRR are not configured. A
planned OPNsense gateway could forward ports on the single public IPv4 to a
private Gateway Service IP via FRR. Its WAN attachment, firewall rules and
TCP/UDP paths are not configured or verified. Nginx Proxy Manager remains the
current HTTP/HTTPS edge; its future role is undecided. Prove an existing
Ingress migration has zero downtime with a continuous load test.

See [Ingress NGINX](../../../infrastructure/ingress-nginx/helmrelease.yaml)
and [application resources](../../../apps/kustomization.yaml).
