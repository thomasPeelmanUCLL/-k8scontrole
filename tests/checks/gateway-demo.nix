{ nixpkgs, system, ... }:

let
  pkgs = nixpkgs.legacyPackages.${system};
  python = pkgs.python3.withPackages (packages: [ packages.pyyaml ]);
in
{
  gateway-demo-delegation = pkgs.runCommand "gateway-demo-delegation" {
    nativeBuildInputs = [ pkgs.kubectl python ];
  } ''
    python - <<'PY'
    import subprocess
    import yaml

    rendered = subprocess.check_output(
        ["kubectl", "kustomize", "${../gateway-demo}"], text=True
    )
    resources = list(yaml.safe_load_all(rendered))

    def find(kind, name, namespace):
        matches = [
            item for item in resources
            if item["kind"] == kind
            and item["metadata"]["name"] == name
            and item["metadata"].get("namespace") == namespace
        ]
        assert len(matches) == 1, (kind, name, namespace, matches)
        return matches[0]

    namespace = "gateway-demo"
    name = "gateway-route-author"
    account = find("ServiceAccount", name, namespace)
    assert account["automountServiceAccountToken"] is False
    role = find("Role", name, namespace)
    assert len(role["rules"]) == 1
    rule = role["rules"][0]
    assert set(rule["apiGroups"]) == {"gateway.networking.k8s.io"}
    assert set(rule["resources"]) == {"httproutes", "tcproutes", "udproutes"}
    assert set(rule["verbs"]) == {"get", "list", "watch", "create", "update", "patch", "delete"}
    assert set(rule) == {"apiGroups", "resources", "verbs"}
    binding = find("RoleBinding", name, namespace)
    assert binding["roleRef"] == {
        "apiGroup": "rbac.authorization.k8s.io", "kind": "Role", "name": name
    }
    subject = {"kind": "ServiceAccount", "name": name, "namespace": namespace}
    assert binding["subjects"] == [subject]
    other_bindings = [
        item for item in resources
        if item["kind"] in {"RoleBinding", "ClusterRoleBinding"}
        and subject in item.get("subjects", [])
    ]
    assert other_bindings == [binding]

    backend_namespace = "gateway-demo-backend"
    for service_name in ("web", "dns"):
        service = find("Service", service_name, backend_namespace)
        assert service["spec"]["ipFamilyPolicy"] == "RequireDualStack"
        assert service["spec"]["ipFamilies"] == ["IPv4", "IPv6"]

    web_config = find("ConfigMap", "web", backend_namespace)
    assert "listen [::]:8080;" in web_config["data"]["default.conf"]
    web = find("Deployment", "web", backend_namespace)
    pod = web["spec"]["template"]["spec"]
    assert any(
        mount["name"] == "config" and mount["mountPath"] == "/etc/nginx/conf.d"
        for mount in pod["containers"][0]["volumeMounts"]
    )
    assert any(
        volume["name"] == "config" and volume["configMap"]["name"] == "web"
        for volume in pod["volumes"]
    )
    PY

    kubectl() {
      if [[ "$1" == -n ]]; then
        echo serviceaccount/gateway-route-author
        return 0
      fi
      case "''${MOCK_MODE:-normal}" in
        api-error) echo "API unavailable" >&2; return 1 ;;
        unexpected-allow) echo yes; return 0 ;;
        unexpected-deny) echo no; return 1 ;;
        invalid-exit) echo no; return 0 ;;
      esac
      case "$4" in
        httproutes.gateway.networking.k8s.io|tcproutes.gateway.networking.k8s.io|udproutes.gateway.networking.k8s.io)
          if [[ " $* " == *" -n gateway-demo "* ]]; then
            echo yes
            return 0
          fi
          ;;
      esac
      echo no
      return 1
    }
    export -f kubectl
    bash ${../gateway-demo/verify-delegation.sh} > /dev/null
    for mode in api-error unexpected-allow unexpected-deny invalid-exit; do
      if MOCK_MODE="$mode" bash ${../gateway-demo/verify-delegation.sh} > /dev/null 2>&1; then
        echo "Verification incorrectly passed: $mode" >&2
        exit 1
      fi
    done
    touch "$out"
  '';
}
