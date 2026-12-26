# Tenant route demonstrations

This directory contains tenant route manifests managed by the platform for
demonstration. The Shores HTTPRoute is staged for a separate, restricted Flux
reconciler and is not active until that reconciler is enabled.

The existing [Gateway demo](../tests/gateway-demo/) includes HTTP, TCP and UDP
routes and a cross-namespace ReferenceGrant. The shared Gateway is owned by
the platform and controls which namespaces can attach. Public HTTPS
certificates, DNS and automatic renewal remain to be configured and verified.
A Let's Encrypt staging Issuer and Certificate are prepared under a suspended
Flux Kustomization; staging certificates are not publicly trusted.

This directory does not isolate repository permissions. Anyone who can
change the platform Flux branch can also change platform infrastructure.
Before onboarding real teams, design and verify separate source access and
tenant isolation.
