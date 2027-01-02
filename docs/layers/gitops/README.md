# GitOps and configuration

## What this layer does

Git records the desired configuration. NixOS builds the VM configurations;
Flux reconciles Kubernetes resources from Git. Removing a resource managed by
a pruning Flux Kustomization can delete it from the cluster.

## Current setup

- [NixOS targets](../../../flake.nix) and [host settings](../../../modules/)
  define the operating-system side. A local cleanup prepares normal host
  targets matching the previously deployed load-balancer, worker and storage
  stages; local derivations matched, but no host was switched for the cleanup.
  Review the intended configuration before any NixOS switch.
- The former `gateway-http-stage-k8s-lb-1` target built on the deployed
  three-backend API and FRR stage, adding an IPv6 HTTP proxy configuration
  without opening the firewall. It was not persistently deployed. A temporary
  activation was rolled back after an immediate local connection failure;
  a later temporary retry returned HTTP 200 locally and restored the baseline.
  Its concurrent API monitor passed 90 samples; the earlier API readiness
  failure remains unexplained.
- Flux's [cluster entry](../../../clusters/flux/flux-system/gotk-sync.yaml)
  points to the GitLab repository and the `feat/cilium-migration` branch.
- Flux reconciles [infrastructure](../../../platform/reconciliation/infrastructure/kustomization.yaml)
  and then [applications](../../../platform/reconciliation/apps/kustomization.yaml).
- On 2027-01-01 Flux applied revision `c42ef85` with a parallel
  component-oriented [platform](../../../platform/) layout and
  [clusters/flux](../../../clusters/flux/) entry; the live paths remained
  unchanged. Local render comparisons found the five proposed resource sets
  identical to their existing counterparts. Flux applied infrastructure path
  switch `2c9c7e7`; its 34-item inventory fingerprint and website resource UIDs
  matched their baselines. Cilium was ready on five nodes, ingress-nginx on
  two replicas, and external IPv6 HTTPS returned HTTP 200. Flux then applied
  apps path switch `af22a0d`; its 11-item inventory fingerprint and the
  Headlamp ServiceAccount UID matched their baselines. The operator reported
  Desktop access after creating a new token. Flux applied shared Gateway path
  switch `91b454d`; its four-item inventory fingerprint and UID matched their
  baselines, Gateway conditions were Accepted and Programmed, and external
  IPv6 HTTPS returned HTTP 200. Flux applied staging TLS path switch
  `ddb1a9d`; its two-item inventory fingerprint matched the baseline, and
  its Issuer and Certificate were Ready. Flux applied production TLS path
  switch `a77c840`; its three-item inventory fingerprint, Issuer,
  Certificate, Secret and ReferenceGrant UIDs, and certificate revision
  matched their baselines. Both Issuer and Certificate were Ready and
  external IPv6 HTTPS returned HTTP 200. Flux applied bootstrap switch
  `01273eb`; its UID and 41-item inventory fingerprint were unchanged,
  and its observed generation matched. All nine Kustomizations reported
  Ready, and the five platform paths and bootstrap path were verified live.
  Flux then applied cleanup `5928652`; all nine Kustomizations were Ready
  and all six checked inventory fingerprints matched their baselines.
  Rolling back to an old path requires restoring the corresponding files from
  Git before changing the live Kustomization path. After cleanup, external
  IPv6 HTTPS timed out while direct Gateway and load-balancer-local HTTPS
  returned 200. No packets were captured on the load balancer during a
  reported retry; the cause remains unverified. On 2027-01-02 the operator
  reported that external access worked again.
- The [Headlamp configuration](../../../platform/headlamp/headlamp.yaml) grants
  `cluster-admin` to the shared `headlamp` ServiceAccount at the operator's
  request. On 2026-12-31 Flux applied revision `69364ba`, an impersonated
  port-forward authorization check succeeded, and the operator reported
  accessing Grafana. Anyone with a valid token for that account can administer
  the entire cluster, including reading Secrets. The binding is separate from
  the existing read-only grants so it can be removed later; removing it
  requires Flux reconciliation. Review Headlamp's existing access paths and
  restrict this elevated access.
- The operator requested removal of the in-cluster Headlamp server while
  retaining desktop access. By 2027-01-01 Flux had applied revision
  `190dfe6` and Helm upgrade `headlamp.v2` had succeeded. The existing
  Helm-managed ServiceAccount retained its UID, and both it and the chart's
  view binding had Helm's `helm.sh/resource-policy: keep` annotation in their
  live metadata and the stored release manifest. The operator reported Desktop
  access with a newly created, 24-hour-requested ServiceAccount token. The
  kubeconfig copied earlier was rejected by the API on Windows and is not a working
  fallback; the token saved in Desktop was separate. Previously issued tokens
  were not revoked.
- On 2027-01-01 Flux applied revision `4c66060` with the same ServiceAccount
  and view binding in the apps inventory. The account UID was unchanged;
  Helm ownership metadata, HelmRelease health and the view, CRD and
  cluster-admin bindings were verified. The operator reported Desktop
  access. Do not remove the account or binding manifests or simply revert
  their adoption: the apps Kustomization prunes removed resources and could
  delete the ServiceAccount. A rollback must retain those manifests, or
  first establish and verify a separate protection and ownership transition.
- On 2027-01-01 Flux applied revision `fac359d`; the Headlamp HelmRelease,
  Deployment, Service, Ingress, `oidc` Secret and Helm release Secrets were
  absent. The `oidc` Secret had no data keys before removal. The Namespace
  and ServiceAccount remained, the ServiceAccount UID was unchanged, and
  the view, CRD and cluster-admin bindings still pointed to it. The operator
  reported that Desktop and its Grafana port-forward still worked. Keep the
  Namespace, account and all bindings; the HelmRepository remains configured
  temporarily for rollback. The NPM proxy and DNS are external to this
  removal and may need separate cleanup.
  To restore the server, restore the previous HelmRelease and Ingress
  manifests without removing the retained account or bindings.
  Reinstallation, including Helm re-adoption of the retained objects, has not
  been tested; it may recreate an empty OIDC Secret. Confirm the account UID,
  bindings, Helm health, Desktop access and web route after any rollback.
- The repository groups platform-owned Shores Namespace, Ingress and
  identities under [platform/tenant-access/shores-of-ebaria](../../../platform/tenant-access/shores-of-ebaria/).
  They remain part of the same infrastructure Kustomization, separate from
  the tenant demo manifests. On 2026-12-26 Flux reconciled the directory move;
  the platform resources remained in its inventory, the Namespace, Ingress,
  Deployment and Service retained their UIDs, and the website returned HTTP 200.
- The live [Shores of Ebaria Flux Kustomization](../../../platform/tenant-reconciliation/shores-of-ebaria/shores-of-ebaria-source.yaml)
  was switched from the app's GitHub `main` branch to the copied manifests
  under `tenants/shores-of-ebaria/k8s` in this repository on 2026-12-26.
  Flux reported Ready, the Deployment and Service retained their UIDs, and
  three Ingress requests returned HTTP 200. The GitHub GitRepository remains
  configured but is no longer the app Kustomization's source. Earlier that
  day the app was switched to a scoped reconciliation ServiceAccount and
  target namespace, with pruning disabled. Its initial health check failed
  because that identity could not
  list ReplicaSets in the app namespace. After granting that list-only
  permission, a requested reconciliation reached Ready at its current
  generation and the website returned HTTP 200 in three samples. While
  pruning is disabled, resources removed from the app source remain in the
  cluster and need review before pruning is restored. The repository's
  [Flux installation](../../../clusters/flux/flux-system/gotk-components.yaml)
  binds `kustomize-controller` to `cluster-admin`; Kustomizations without a
  restricted reconciliation identity can therefore have cluster-wide effects.
  On 2026-12-26, selected live authorization checks confirmed that the
  controller identity could create Namespaces and ClusterRoleBindings.
- On 2026-12-26 the app Kustomization excluded the existing Namespace from
  its inventory while pruning was disabled. The infrastructure Kustomization
  then adopted the same protected Namespace, and the website returned HTTP
  200. A clean bootstrap remains unverified.
- On 2026-12-26 the app Kustomization excluded the existing website Ingress
  from its inventory while pruning was disabled. The infrastructure
  Kustomization adopted the same Ingress with its routing unchanged and
  prune protection enabled. Three IPv4 NodePort requests returned HTTP 200.
  A clean bootstrap remains unverified.
- A Flux reconciliation ServiceAccount in `flux-system` has a RoleBinding
  granting selected Service and Deployment permissions and permission to list
  ReplicaSets in `shores-of-ebaria`. On 2026-12-26 selected impersonated
  authorization checks and server-side dry runs passed, including denial of
  Ingress creation. Subsequent checks allowed listing ReplicaSets only in the
  app namespace and denied selected other ReplicaSet operations. The Role
  does not include deletion; pruning remains disabled. These checks do not
  prove all permissions, and this scoping alone is not sufficient to trust
  team-controlled workloads. A rendered extra Namespace can be renamed by the
  target-namespace transformer rather than excluded; Namespace RBAC must still
  prevent the scoped identity from changing it.
- A separate HTTPRoute-only team identity exists in `shores-of-ebaria`.
  Selected impersonated permission checks and admission dry runs passed on
  2026-12-26. A temporary Secret-bound token authenticated on control-1 and
  passed selected permission and admission checks; its Secret and local files
  were removed. Infrastructure subsequently applied the Gateway access
  label to the same protected Namespace. A temporary route created while
  impersonating this identity attached and served HTTP through the Gateway
  NodePort, then was removed. Remote access and credential delivery remain
  unverified.
- A separate Flux route Kustomization was deployed suspended on 2026-12-26.
  Its distinct ServiceAccount passed selected impersonated HTTPRoute
  authorization and admission checks and was denied selected other
  permissions. It depends on infrastructure and the platform Gateway. Its
  source was changed to this repository's `tenants/shores-of-ebaria` directory
  and verified live while suspended. The repository subsequently changed its
  path to the `routes` subdirectory, and the reconciler was verified still
  suspended. On 2026-12-26 the enabled reconciler became Ready with only the
  HTTPRoute in its inventory. The route was accepted, its references resolved,
  and three requests through the Gateway NodePort returned HTTP 200. Pruning is
  disabled by the operator's choice: removing route YAML from Git does not
  delete the live HTTPRoute. An administrator must review and remove retired
  routes. All effective permissions remain unverified.
- On 2026-12-26 the app's GitHub `main` branch contained a Namespace manifest
  along with its Deployment, Service and Ingress. Do not remove or transfer
  that Namespace while pruning is enabled without first protecting it from
  deletion and verifying ownership; deleting a namespace removes its contents.
- On 2026-12-26, the app Kustomization was Ready, its Deployment had two
  available replicas, and the existing Ingress HTTP NodePort returned 200 on
  control-1. The pods used the `default` ServiceAccount; selected
  impersonated checks denied that identity access to get Secrets and create
  pods in the app namespace, patch the Namespace, or create
  ClusterRoleBindings. These checks do not establish all of its permissions
  or make team-controlled workload manifests safe.
- Shores of Ebaria is intended to be an independent, untrusted tenant. Do not
  extend write access to the reconciled manifests until the Flux
  identity is scoped and the workload, Service exposure, Ingress hostname,
  network and namespace-resource boundaries have been designed and verified.
  Preserve the existing Ingress during the transition. These safeguards are
  not yet established. On 2026-12-26 the operator reported that the team
  could push directly to the app's `main` branch and chose to leave automatic
  app reconciliation enabled while containment is improved. The operator
  subsequently clarified that this is a platform-controlled demonstration
  simulating a team, not an actual separate team onboarding.
- On 2026-12-26, a server-side dry run of the baseline Pod Security
  enforcement label produced no existing-pod warnings; a restricted-level
  dry run warned that both website pods violated several requirements.
  Neither label was applied. No Kubernetes NetworkPolicy was listed in the
  app namespace, and no Cilium network policies were listed cluster-wide.
  These observations do not prove complete network or workload isolation.
- In an isolated Flux setup test on 2026-12-26, a temporary Namespace created
  with the prune-disabled label no longer had that label after Flux
  reconciled it from a source without the label. The setup script incorrectly
  reported success without checking for the label. Do not rely on that
  initial label for protection. A subsequent patch included the label in
  the rendered test Namespace, and the label survived one reconciliation.
  The operator then excluded that Namespace from the test Kustomization;
  its inventory contained only the marker Service, while the same Namespace
  remained active and protected for 30 seconds. The operator re-included the
  same Namespace without protection, then excluded it again; it was deleted.
  The test Kustomization was suspended and the remaining temporary resources
  were removed afterward. The application Namespace was not involved in
  this isolated experiment.
- On 2026-12-17, Flux reported Gateway API `v1.6.3` CRDs applied from the
  upstream Git tag, infrastructure and platform Gateway reconciled, and
  the cert-manager HelmRelease Ready. CRD pruning is disabled to avoid
  deleting custom resources. Reconciliation does not prove Gateway traffic.
- The Flux source credential is provisioned separately. CI runs
  `nix flake check`, including the checks collected by
  [tests/flake-checks.nix](../../../tests/flake-checks.nix) from
  [tests/checks](../../../tests/checks/). The GitLab job runs for merge
  requests and the default branch, not every branch push.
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
