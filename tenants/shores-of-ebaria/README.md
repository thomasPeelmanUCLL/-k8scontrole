# Shores of Ebaria demo

The `k8s` directory mirrors the application manifests, and `routes` contains
the Gateway HTTPRoute. Separate Flux Kustomizations use scoped identities for
the application and routes. Both have pruning disabled: removing a manifest
does not delete its live resource.

The application Kustomization excludes the copied Namespace and Ingress.
Their live definitions are managed by platform infrastructure, so editing the
copies in `k8s` does not change those resources. The existing Ingress remains
in place while the Gateway route is tested.

This folder is a platform-controlled simulation, not an access boundary for
real teams. DNS, HTTPS and external Gateway reachability are not configured
by these files.
