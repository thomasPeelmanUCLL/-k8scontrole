# GitOps and configuration

## What this layer does

Git records the desired configuration. NixOS builds the VM configurations;
Flux reconciles Kubernetes resources from Git. Removing a resource managed by
a pruning Flux Kustomization can delete it from the cluster.

## Current setup

- [NixOS targets](../../../flake.nix) and [host settings](../../../modules/)
  define the operating-system side. Apply the staged targets used by the
  running hosts rather than assuming every default target is safe.
- Flux's [cluster entry](../../../clusters/lab/flux-system/gotk-sync.yaml)
  points to the GitLab repository and the `feat/cilium-migration` branch.
- Flux reconciles [infrastructure](../../../infrastructure/kustomization.yaml)
  and then [applications](../../../apps/kustomization.yaml).
- The repository configures Gateway API `v1.6.3` CRDs from the upstream Git
  tag before infrastructure, and a separate platform Gateway reconciliation
  afterward. CRD pruning is disabled to avoid deleting custom resources.
  These new dependencies and the cert-manager chart remain unverified live.
- The Flux source credential is provisioned separately. CI runs
  `nix flake check`, including the checks in
  [tests/flake-checks.nix](../../../tests/flake-checks.nix).
- No central NixOS builder or automatic VM deployment is configured in the
  repository. Manual VM-side configuration has not been checked.

## Intended change

Demonstrate the assignment's one-command rebuild and bootstrap, including a
secure credential procedure. Flux was approved instead of Argo CD; confirm the
classroom GitHub repository requirements separately.

The planned OPNsense and L2 network are not configured by this repository.
Decide how to back up and reproduce their configuration securely; record no
secrets in Git. Update NixOS and Flux network values only after the new
addresses and staged migration are confirmed.

Plan automatic Git updates using one builder for the host-specific NixOS
targets, followed by transfer and switching on each VM. Define approval,
sequential rollout, health checks and rollback before enabling it. This is
separate from Flux's Kubernetes reconciliation and must preserve the correct
staged target for each host.
