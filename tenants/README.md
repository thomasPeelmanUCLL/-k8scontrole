# Tenant route demonstrations

This directory contains a platform-managed tenant demonstration. Shores
application and route manifests are in separate subdirectories for their
respective Flux reconcilers. The application source change was verified live;
its HTTPRoute reconciler is enabled and was verified live through the Gateway
NodePort. Public DNS, HTTPS and external reachability remain unverified.

The existing [Gateway demo](../tests/gateway-demo/) includes HTTP, TCP and UDP
routes and a cross-namespace ReferenceGrant. The shared Gateway is owned by
the platform and controls which namespaces can attach. Public HTTPS
certificates, DNS and automatic renewal remain to be configured and verified.
A Let's Encrypt HTTP-01 staging Issuer and Certificate are prepared under a
suspended Flux Kustomization; the configuration has not been deployed.
Staging certificates are not publicly trusted.

This directory does not isolate repository permissions. Anyone who can
change the platform Flux branch can also change platform infrastructure.
Before onboarding real teams, design and verify separate source access and
tenant isolation.
