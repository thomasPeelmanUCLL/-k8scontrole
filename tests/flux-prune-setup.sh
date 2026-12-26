#!/usr/bin/env bash
# Sets up an isolated Flux pruning experiment; it does not run the pruning step.
# Temporary resources remain after success or failure for inspection.
set -euo pipefail

[[ $(hostname) == k8s-control-1 ]] || {
  echo "Run on k8s-control-1" >&2
  exit 1
}
sudo -v
k() { sudo timeout 210 kubectl "$@"; }

test_ns=$(k create -f - -o jsonpath='{.metadata.name}' <<'YAML'
apiVersion: v1
kind: Namespace
metadata:
  generateName: flux-prune-check-
YAML
)
[[ $test_ns =~ ^flux-prune-check-[a-z0-9]{5}$ ]] || {
  echo "Unexpected namespace name: $test_ns; stop and inspect it" >&2
  exit 1
}
echo "Temporary resources will be named: $test_ns"
echo "If any step fails, stop and send the output; do not rerun."

k create -f - <<YAML
apiVersion: v1
kind: ServiceAccount
metadata:
  name: $test_ns
  namespace: flux-system
automountServiceAccountToken: false
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: $test_ns
rules:
  - apiGroups: [""]
    resources: ["namespaces"]
    resourceNames: ["$test_ns"]
    verbs: ["get", "patch", "update", "delete"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: $test_ns
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: $test_ns
subjects:
  - kind: ServiceAccount
    name: $test_ns
    namespace: flux-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: $test_ns
  namespace: $test_ns
rules:
  - apiGroups: [""]
    resources: ["services"]
    verbs: ["get", "list", "watch", "create", "patch", "update", "delete"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: $test_ns
  namespace: $test_ns
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: $test_ns
subjects:
  - kind: ServiceAccount
    name: $test_ns
    namespace: flux-system
YAML

identity=(
  "--as=system:serviceaccount:flux-system:$test_ns"
  --as-group=system:serviceaccounts
  --as-group=system:serviceaccounts:flux-system
  --as-group=system:authenticated
)
expect() {
  local expected=$1 result status=0
  shift
  result=$(k auth can-i "$@" "${identity[@]}") || status=$?
  if [[ $result != "$expected" ]] ||
     [[ $expected == yes && $status != 0 ]] ||
     [[ $expected == no && $status != 1 ]]; then
    printf 'FAILED: expected %s for %s; got %s (exit %s)\n' \
      "$expected" "$*" "${result:-<empty>}" "$status" >&2
    exit 1
  fi
  printf 'OK: %s %s\n' "$expected" "$*"
}
expect yes patch "namespaces/$test_ns"
expect yes delete "namespaces/$test_ns"
expect yes create services -n "$test_ns"
expect no create namespaces
expect no patch namespaces/shores-of-ebaria
expect no delete namespaces/shores-of-ebaria
expect no patch services/shores-of-ebaria-website -n shores-of-ebaria
expect no patch deployments.apps/shores-of-ebaria-website -n shores-of-ebaria
expect no patch ingresses.networking.k8s.io/shores-of-ebaria-website-ingress -n shores-of-ebaria
expect no create deployments.apps -n "$test_ns"
expect no patch deployments.apps/shores-of-ebaria-website -n "$test_ns"
expect no create ingresses.networking.k8s.io -n "$test_ns"
expect no patch ingresses.networking.k8s.io/shores-of-ebaria-website-ingress -n "$test_ns"

k create -f - <<YAML
apiVersion: source.toolkit.fluxcd.io/v1
kind: GitRepository
metadata:
  name: $test_ns
  namespace: flux-system
spec:
  interval: 10m
  timeout: 1m
  url: https://github.com/thomasPeelmanUCLL/shores-of-ebaria
  ref:
    commit: a2aa93f1cd16f9cc77c45362ce6dd125896c760a
YAML
k -n flux-system wait --for=condition=Ready "gitrepository/$test_ns" --timeout=180s
revision=$(k -n flux-system get "gitrepository/$test_ns" -o jsonpath='{.status.artifact.revision}')
[[ $revision == *a2aa93f1cd16f9cc77c45362ce6dd125896c760a ]] || {
  echo "Unexpected source revision: $revision" >&2
  exit 1
}

k create -f - <<YAML
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: $test_ns
  namespace: flux-system
spec:
  interval: 10m
  timeout: 2m
  sourceRef:
    kind: GitRepository
    name: $test_ns
  path: ./k8s
  targetNamespace: $test_ns
  serviceAccountName: $test_ns
  prune: true
  deletionPolicy: Orphan
  patches:
    - target:
        version: v1
        kind: Namespace
        name: shores-of-ebaria
      patch: |-
        - op: replace
          path: /metadata/name
          value: $test_ns
        - op: add
          path: /metadata/labels
          value:
            kustomize.toolkit.fluxcd.io/prune: disabled
    - target:
        version: v1
        kind: Service
        name: shores-of-ebaria-website
      patch: |-
        - op: replace
          path: /metadata/name
          value: marker
        - op: replace
          path: /spec
          value:
            clusterIP: None
            ports:
              - port: 80
    - patch: |-
        \$patch: delete
        apiVersion: apps/v1
        kind: Deployment
        metadata:
          name: shores-of-ebaria-website
          namespace: shores-of-ebaria
    - patch: |-
        \$patch: delete
        apiVersion: networking.k8s.io/v1
        kind: Ingress
        metadata:
          name: shores-of-ebaria-website-ingress
          namespace: shores-of-ebaria
YAML
k -n flux-system wait --for=condition=Ready "kustomization/$test_ns" --timeout=180s
echo "=== Test inventory ==="
inventory=$(k -n flux-system get "kustomization/$test_ns" \
  -o jsonpath='{range .status.inventory.entries[*]}{.id}{"\n"}{end}')
printf '%s\n' "$inventory"
[[ $(printf '%s\n' "$inventory" | wc -l) -eq 2 ]]
printf '%s\n' "$inventory" | grep -Fxq "_${test_ns}__Namespace"
printf '%s\n' "$inventory" | grep -Fxq "${test_ns}_marker__Service"
echo "=== Namespace and marker ==="
k get namespace "$test_ns" --show-labels
k -n "$test_ns" get service marker
prune_label=$(k get namespace "$test_ns" \
  -o jsonpath='{.metadata.labels.kustomize\.toolkit\.fluxcd\.io/prune}')
if [[ $prune_label != disabled ]]; then
  echo "FAILED: temporary Namespace is not protected from pruning" >&2
  exit 1
fi
echo "Setup passed. Test resources remain in place for the pruning step."
echo "Send this output before continuing."
