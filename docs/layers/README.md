# Platform layers

These pages explain how the pieces fit together. Each distinguishes the
observed or configured setup from the intended end product; an intended path
is not proof that it works yet. Coding assistants should read the relevant
pages before changing a layer and update them when the behavior changes.
Check configuration and live state where needed, since these pages describe
the last known state.

1. [Instances and control plane](./instances-control-plane/README.md)
2. [CloudStack and instance networking](./instance-network/README.md)
3. [Kubernetes networking](./kubernetes-network/README.md)
4. [BGP and service routing](./bgp-routing/README.md)
5. [Application edge and Gateway](./application-edge/README.md)
6. [Identity and certificates](./identity-certificates/README.md)
7. [Storage](./storage/README.md)
8. [GitOps and configuration](./gitops/README.md)
9. [Operations and evidence](./operations/README.md)

For the complete intended result, see the
[target architecture](../TARGET_ARCHITECTURE.md). For current risks, see the
[production-readiness worklist](../../PRODUCTION_READINESS.md).
