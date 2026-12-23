#!/usr/bin/env bash
set -euo pipefail

identity=(
  --as=system:serviceaccount:gateway-demo:gateway-route-author
  --as-group=system:serviceaccounts
  --as-group=system:serviceaccounts:gateway-demo
  --as-group=system:authenticated
)

expect() {
  local expected=$1 result status=0
  shift
  result=$(kubectl auth can-i "$@" "${identity[@]}") || status=$?
  if [[ "$result" != "$expected" ]] ||
    [[ "$expected" == yes && "$status" != 0 ]] ||
    [[ "$expected" == no && "$status" != 1 ]]; then
    printf 'FAILED: expected %s for %s; got %s (exit %s)\n' \
      "$expected" "$*" "${result:-<no answer>}" "$status" >&2
    exit 1
  fi
  printf 'OK: %s %s\n' "$expected" "$*"
}

kubectl -n gateway-demo get serviceaccount gateway-route-author -o name

for resource in httproutes.gateway.networking.k8s.io \
  tcproutes.gateway.networking.k8s.io udproutes.gateway.networking.k8s.io; do
  for verb in get list watch create update patch delete; do
    expect yes "$verb" "$resource" -n gateway-demo
  done
  expect no create "$resource" -n gateway-demo-backend
done

expect no create namespaces
for namespace in gateway-demo gateway-demo-backend; do
  expect no update "namespaces/$namespace"
  expect no patch "namespaces/$namespace"
done
expect no create gateways.gateway.networking.k8s.io -n gateway-demo
expect no update gateways.gateway.networking.k8s.io -n platform-gateway
expect no patch gateways.gateway.networking.k8s.io -n platform-gateway
expect no create referencegrants.gateway.networking.k8s.io -n gateway-demo-backend
expect no create rolebindings.rbac.authorization.k8s.io -n gateway-demo
expect no create pods -n gateway-demo
expect no get secrets -n gateway-demo

echo "Demo identity passed these delegation checks."
