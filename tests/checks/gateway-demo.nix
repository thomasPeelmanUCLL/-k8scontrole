{ nixpkgs, system, ... }:

let
  pkgs = nixpkgs.legacyPackages.${system};
  python = pkgs.python3.withPackages (packages: [ packages.pyyaml ]);
  policyPython = pkgs.python3.withPackages (packages: [ packages.pyyaml packages.cel-python ]);
in
{
  ingress-gateway-migration-demo = pkgs.runCommand "ingress-gateway-migration-demo" {
    nativeBuildInputs = [ pkgs.kubectl python ];
  } ''
    python - <<'PY'
    import subprocess
    import yaml

    def render(path):
        return list(yaml.safe_load_all(subprocess.check_output(
            ["kubectl", "kustomize", path], text=True
        )))

    resources = render("${../ingress-gateway-migration}")
    assert len(resources) == 4
    by_kind = {resource["kind"]: resource for resource in resources}
    assert set(by_kind) == {"Deployment", "Service", "Ingress", "HTTPRoute"}
    for resource in resources:
        assert resource["metadata"]["name"] == "shores-migration-demo"
        assert resource["metadata"]["namespace"] == "shores-of-ebaria"
    deployment = by_kind["Deployment"]["spec"]
    service = by_kind["Service"]["spec"]
    assert service["selector"] == deployment["selector"]["matchLabels"]
    assert service["selector"] == deployment["template"]["metadata"]["labels"]
    original, = (
        resource for resource in render("${../../tenants/shores-of-ebaria/k8s}")
        if resource["kind"] == "Deployment"
    )
    assert deployment["template"]["spec"]["containers"][0]["image"] == \
        original["spec"]["template"]["spec"]["containers"][0]["image"]
    hostname = "demo.shores-of-ebaria.tenants.iswleuven.be"
    ingress = by_kind["Ingress"]["spec"]
    assert ingress["ingressClassName"] == "nginx"
    assert ingress["rules"][0]["host"] == hostname
    assert ingress["rules"][0]["http"]["paths"][0]["backend"]["service"] == {
        "name": "shores-migration-demo", "port": {"number": 80}
    }
    route = by_kind["HTTPRoute"]["spec"]
    assert route["hostnames"] == [hostname]
    assert route["parentRefs"] == [{
        "name": "shared", "namespace": "platform-gateway", "sectionName": "http"
    }]
    assert route["rules"][0]["backendRefs"] == [{
        "name": "shores-migration-demo", "port": 80
    }]
    assert route["rules"][0]["filters"] == [{
        "type": "ResponseHeaderModifier",
        "responseHeaderModifier": {
            "set": [{"name": "X-Migration-Path", "value": "gateway"}],
        },
    }]

    demo = "${../ingress-gateway-migration}"
    route_stages = render(demo + "/routes/via-ingress")
    assert len(route_stages) == 2
    stage_by_kind = {item["kind"]: item for item in route_stages}
    assert set(stage_by_kind) == {"HTTPRoute", "ReferenceGrant"}
    grant = stage_by_kind["ReferenceGrant"]
    assert grant["metadata"] == {
        "name": "shores-migration-ingress", "namespace": "ingress-nginx",
    }
    assert grant["spec"] == {
        "from": [{
            "group": "gateway.networking.k8s.io",
            "kind": "HTTPRoute",
            "namespace": "shores-of-ebaria",
        }],
        "to": [{
            "group": "",
            "kind": "Service",
            "name": "ingress-nginx-controller",
        }],
    }
    ingress_route = stage_by_kind["HTTPRoute"]
    assert ingress_route["metadata"] == by_kind["HTTPRoute"]["metadata"]
    ingress_rule = ingress_route["spec"]["rules"][0]
    assert ingress_rule["backendRefs"] == [{
        "name": "ingress-nginx-controller",
        "namespace": "ingress-nginx",
        "port": 80,
    }]
    assert ingress_rule["filters"][0]["responseHeaderModifier"]["set"] == [{
        "name": "X-Migration-Path", "value": "ingress",
    }]
    ingress_rule["backendRefs"] = route["rules"][0]["backendRefs"]
    ingress_rule["filters"][0]["responseHeaderModifier"]["set"][0]["value"] = "gateway"
    assert ingress_route["spec"] == route
    warmup, = render(demo + "/routes/warmup")
    assert warmup["kind"] == "HTTPRoute"
    assert warmup["metadata"] == {
        "name": "shores-migration-warmup", "namespace": "shores-of-ebaria",
    }
    warmup_spec = warmup["spec"]
    assert warmup_spec["hostnames"] == [
        "migration-warmup.shores-of-ebaria.tenants.iswleuven.be"
    ]
    assert warmup_spec["rules"][0]["filters"][0]["responseHeaderModifier"]["set"] == [{
        "name": "X-Migration-Path", "value": "warmup",
    }]
    warmup_spec["hostnames"] = route["hostnames"]
    warmup_spec["rules"][0]["filters"][0]["responseHeaderModifier"]["set"][0]["value"] = "gateway"
    assert warmup_spec == route
    before = render(demo + "/proxy/base")
    after = render(demo + "/proxy/gateway")
    assert len(before) == len(after) == 4
    keyed = lambda items: {
        (item["kind"], item["metadata"]["name"]): item for item in items
    }
    initial, final = keyed(before), keyed(after)
    assert set(initial) == set(final) == {
        ("ConfigMap", "migration-proxy-ingress"),
        ("ConfigMap", "migration-proxy-gateway"),
        ("Deployment", "migration-proxy"),
        ("Service", "migration-proxy"),
    }
    for item in before:
        assert item["metadata"]["namespace"] == "shores-of-ebaria"
    for phase, upstream in (
        ("ingress", "ingress-nginx-controller.ingress-nginx.svc.cluster.local:80"),
        ("gateway", "198.18.0.1:80"),
    ):
        config = initial[("ConfigMap", "migration-proxy-" + phase)]["data"]["default.conf"]
        assert "proxy_pass http://" + upstream + ";" in config
        assert "add_header X-Migration-Path " + phase + " always;" in config
        assert "proxy_hide_header X-Migration-Path;" in config
        assert "server_name " + hostname + ";" in config
        assert "listen 8080 default_server;" in config and "return 404;" in config
    proxy = initial[("Deployment", "migration-proxy")]["spec"]
    assert proxy["replicas"] == 2
    assert proxy["strategy"]["rollingUpdate"]["maxUnavailable"] == 0
    assert proxy["template"]["spec"]["volumes"][0]["configMap"]["name"] == "migration-proxy-ingress"
    proxy_service = initial[("Service", "migration-proxy")]["spec"]
    assert proxy_service["selector"] == proxy["selector"]["matchLabels"]
    assert proxy_service["type"] == "NodePort"
    assert proxy_service["ports"][0]["nodePort"] == 31881
    assert proxy_service["ports"][0]["targetPort"] == 8080
    final_proxy = final[("Deployment", "migration-proxy")]["spec"]
    assert final_proxy["template"]["spec"]["volumes"][0]["configMap"]["name"] == "migration-proxy-gateway"
    final_proxy["template"]["spec"]["volumes"][0]["configMap"]["name"] = "migration-proxy-ingress"
    assert final == initial
    PY
    python "${../ingress-gateway-migration}/test_load_test.py"
    touch $out
  '';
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
  gateway-tenant-hostnames = pkgs.runCommand "gateway-tenant-hostnames" {
    nativeBuildInputs = [ pkgs.kubectl policyPython ];
  } ''
    python - <<'PY'
    import subprocess
    import celpy
    import yaml

    def render(path):
        output = subprocess.check_output(["kubectl", "kustomize", path], text=True)
        return list(yaml.safe_load_all(output))

    resources = render("${../../infrastructure/platform-gateway}")
    policy, = (r for r in resources if r["kind"] == "ValidatingAdmissionPolicy")
    binding, = (r for r in resources if r["kind"] == "ValidatingAdmissionPolicyBinding")
    assert policy["spec"]["failurePolicy"] == "Fail"
    rules, = policy["spec"]["matchConstraints"]["resourceRules"]
    assert set(rules["apiGroups"]) == {"gateway.networking.k8s.io"}
    assert set(rules["apiVersions"]) == {"*"}
    assert set(rules["operations"]) == {"CREATE", "UPDATE"}
    assert set(rules["resources"]) == {"httproutes", "grpcroutes"}
    assert binding["spec"]["policyName"] == policy["metadata"]["name"]
    assert set(binding["spec"]["validationActions"]) == {"Deny", "Audit"}

    expression, = policy["spec"]["validations"]
    environment = celpy.Environment()
    program = environment.program(environment.compile(expression["expression"]))

    shared = {"name": "shared", "namespace": "platform-gateway"}
    other = {"name": "other", "namespace": "platform-gateway"}
    cases = [
        ("apex", "team-a", [shared], ["team-a.tenants.iswleuven.be"], True),
        ("subdomain", "team-a", [shared], ["app.team-a.tenants.iswleuven.be"], True),
        ("wildcard", "team-a", [shared], ["*.team-a.tenants.iswleuven.be"], True),
        ("nested wildcard", "team-a", [shared], ["*.app.team-a.tenants.iswleuven.be"], True),
        ("multiple valid", "team-a", [shared], ["team-a.tenants.iswleuven.be", "*.team-a.tenants.iswleuven.be"], True),
        ("reserved hostname", "shores-of-ebaria", [shared], ["ebaria.tenants.iswleuven.be"], True),
        ("reserved and original", "shores-of-ebaria", [shared], ["ebaria.tenants.iswleuven.be", "shores-of-ebaria.tenants.iswleuven.be"], True),
        ("reserved in matching namespace", "ebaria", [shared], ["ebaria.tenants.iswleuven.be"], False),
        ("reserved in other namespace", "team-a", [shared], ["ebaria.tenants.iswleuven.be"], False),
        ("reserved subdomain not granted", "shores-of-ebaria", [shared], ["app.ebaria.tenants.iswleuven.be"], False),
        ("reserved wildcard not granted", "shores-of-ebaria", [shared], ["*.ebaria.tenants.iswleuven.be"], False),
        ("matching namespace subdomain", "ebaria", [shared], ["app.ebaria.tenants.iswleuven.be"], True),
        ("other tenant", "team-a", [shared], ["team-b.tenants.iswleuven.be"], False),
        ("mixed", "team-a", [shared], ["team-a.tenants.iswleuven.be", "team-b.tenants.iswleuven.be"], False),
        ("broader wildcard", "team-a", [shared], ["*.tenants.iswleuven.be"], False),
        ("suffix spoof", "team-a", [shared], ["not-team-a.tenants.iswleuven.be"], False),
        ("extra suffix", "team-a", [shared], ["team-a.tenants.iswleuven.be.example.org"], False),
        ("missing hosts", "team-a", [shared], None, False),
        ("empty hosts", "team-a", [shared], [], False),
        ("multiple parents", "team-a", [other, shared], ["team-b.tenants.iswleuven.be"], False),
        ("explicit defaults", "team-a", [shared | {"group": "gateway.networking.k8s.io", "kind": "Gateway"}], ["team-b.tenants.iswleuven.be"], False),
        ("same namespace", "platform-gateway", [{"name": "shared"}], ["team-b.tenants.iswleuven.be"], False),
        ("other gateway", "team-a", [other], ["team-b.tenants.iswleuven.be"], True),
        ("same name elsewhere", "team-a", [{"name": "shared"}], ["team-b.tenants.iswleuven.be"], True),
        ("other kind", "team-a", [shared | {"kind": "Service"}], ["team-b.tenants.iswleuven.be"], True),
        ("other group", "team-a", [shared | {"group": "example.org"}], ["team-b.tenants.iswleuven.be"], True),
        ("no parents", "team-a", None, None, True),
    ]
    for label, namespace, parents, hosts, expected in cases:
        spec = {}
        if parents is not None:
            spec["parentRefs"] = parents
        if hosts is not None:
            spec["hostnames"] = hosts
        result = program.evaluate({
            "object": celpy.json_to_cel({"spec": spec}),
            "request": celpy.json_to_cel({"namespace": namespace}),
        })
        assert bool(result) is expected, (label, result)

    demo = render("${../gateway-demo}")
    route, = (r for r in demo if r["kind"] == "HTTPRoute")
    result = program.evaluate({
        "object": celpy.json_to_cel(route),
        "request": celpy.json_to_cel({"namespace": route["metadata"]["namespace"]}),
    })
    assert bool(result), "Demo HTTPRoute must satisfy the tenant hostname policy"

    gateway, = (r for r in resources if r["kind"] == "Gateway")
    listeners = {listener["name"]: listener for listener in gateway["spec"]["listeners"]}
    assert listeners["http"]["allowedRoutes"]["namespaces"] == {
        "from": "Selector",
        "selector": {"matchLabels": {"platform.example.org/gateway-access": "allowed"}},
    }
    for kind, listener_name, protocol, port in (
        ("TCPRoute", "tcp", "TCP", 8080),
        ("UDPRoute", "udp", "UDP", 5353),
    ):
        listener = listeners[listener_name]
        assert listener["protocol"] == protocol and listener["port"] == port
        route, = (r for r in demo if r["kind"] == kind)
        assert route["spec"]["parentRefs"] == [{
            "name": gateway["metadata"]["name"],
            "namespace": gateway["metadata"]["namespace"],
            "sectionName": listener_name,
        }]
        assert listener["allowedRoutes"]["namespaces"] == {
            "from": "Selector",
            "selector": {"matchLabels": {
                "platform.example.org/gateway-access": "allowed",
                "kubernetes.io/metadata.name": route["metadata"]["namespace"],
            }},
        }
    PY
    touch "$out"
  '';
  gateway-tls-staging = pkgs.runCommand "gateway-tls-staging" {
    nativeBuildInputs = [ pkgs.kubectl python ];
  } ''
    python - <<'PY'
    import subprocess
    import yaml

    with open("${../../clusters/lab/gateway-tls.yaml}") as file:
        kustomization = yaml.safe_load(file)
    spec = kustomization["spec"]
    assert spec["suspend"] is False
    assert spec["prune"] is False
    assert spec["path"] == "./infrastructure/platform-gateway-tls"
    assert spec["sourceRef"] == {"kind": "GitRepository", "name": "flux-system"}
    assert spec["dependsOn"] == [
        {"name": "infrastructure"}, {"name": "platform-gateway"}
    ]

    def render(path):
        output = subprocess.check_output(["kubectl", "kustomize", path], text=True)
        return list(yaml.safe_load_all(output))

    resources = render("${../../infrastructure/platform-gateway-tls}")
    assert {resource["kind"] for resource in resources} == {"Issuer", "Certificate"}
    issuer, = (resource for resource in resources if resource["kind"] == "Issuer")
    certificate, = (
        resource for resource in resources if resource["kind"] == "Certificate"
    )
    assert issuer["metadata"]["namespace"] == "shores-of-ebaria"
    assert certificate["metadata"]["namespace"] == "shores-of-ebaria"
    acme = issuer["spec"]["acme"]
    assert acme["server"] == "https://acme-staging-v02.api.letsencrypt.org/directory"
    assert acme["solvers"] == [{
        "http01": {"gatewayHTTPRoute": {
            "serviceType": "ClusterIP",
            "parentRefs": [{
                "name": "shared", "namespace": "platform-gateway",
                "kind": "Gateway", "sectionName": "http",
            }],
        }}
    }]
    assert certificate["spec"]["issuerRef"] == {
        "name": issuer["metadata"]["name"],
        "kind": "Issuer",
        "group": "cert-manager.io",
    }
    assert certificate["spec"]["privateKey"]["rotationPolicy"] == "Always"
    route, = (
        resource for resource in render("${../../tenants/shores-of-ebaria/routes}")
        if resource["metadata"]["name"] == "shores-of-ebaria-website"
    )
    assert certificate["spec"]["dnsNames"] == route["spec"]["hostnames"]
    gateway, = (
        resource for resource in render("${../../infrastructure/platform-gateway}")
        if resource["kind"] == "Gateway"
    )
    listener, = (
        item for item in gateway["spec"]["listeners"] if item["name"] == "http"
    )
    assert listener["protocol"] == "HTTP" and listener["port"] == 80
    namespaces = listener["allowedRoutes"]["namespaces"]
    assert namespaces["from"] == "Selector"
    tenant_namespace, = (
        resource for resource in render("${../../infrastructure}")
        if resource["kind"] == "Namespace"
        and resource["metadata"]["name"] == certificate["metadata"]["namespace"]
    )
    labels = tenant_namespace["metadata"]["labels"]
    assert all(
        labels.get(key) == value
        for key, value in namespaces["selector"]["matchLabels"].items()
    )
    assert {listener["protocol"] for listener in gateway["spec"]["listeners"]} == {
        "HTTP", "HTTPS", "TCP", "UDP"
    }
    PY
    touch "$out"
  '';
  gateway-tls-production = pkgs.runCommand "gateway-tls-production" {
    nativeBuildInputs = [ pkgs.kubectl python ];
  } ''
    python - <<'PY'
    import subprocess
    import yaml

    with open("${../../clusters/lab/gateway-tls-production.yaml}") as file:
        spec = yaml.safe_load(file)["spec"]
    assert spec["suspend"] is False
    assert spec["prune"] is False
    assert spec["path"] == "./infrastructure/platform-gateway-tls-production"
    assert spec["sourceRef"] == {"kind": "GitRepository", "name": "flux-system"}
    assert spec["dependsOn"] == [
        {"name": "infrastructure"}, {"name": "platform-gateway"}
    ]

    def render_all(path):
        output = subprocess.check_output(["kubectl", "kustomize", path], text=True)
        return list(yaml.safe_load_all(output))

    def render(path):
        return {resource["kind"]: resource for resource in render_all(path)}

    production = render("${../../infrastructure/platform-gateway-tls-production}")
    staging = render("${../../infrastructure/platform-gateway-tls}")
    assert set(production) == {"Issuer", "Certificate", "ReferenceGrant"}
    issuer = production["Issuer"]
    certificate = production["Certificate"]
    grant = production["ReferenceGrant"]
    assert issuer["metadata"]["namespace"] == "shores-of-ebaria"
    assert certificate["metadata"]["namespace"] == "shores-of-ebaria"
    assert issuer["spec"]["acme"]["server"] == "https://acme-v02.api.letsencrypt.org/directory"
    assert issuer["spec"]["acme"]["solvers"] == staging["Issuer"]["spec"]["acme"]["solvers"]
    assert issuer["spec"]["acme"]["privateKeySecretRef"] != staging["Issuer"]["spec"]["acme"]["privateKeySecretRef"]
    assert certificate["spec"]["issuerRef"] == {
        "name": issuer["metadata"]["name"],
        "kind": "Issuer",
        "group": "cert-manager.io",
    }
    assert certificate["spec"]["secretName"] != staging["Certificate"]["spec"]["secretName"]
    assert certificate["spec"]["dnsNames"] == staging["Certificate"]["spec"]["dnsNames"]
    assert certificate["spec"]["privateKey"]["rotationPolicy"] == "Always"
    assert grant["metadata"]["namespace"] == certificate["metadata"]["namespace"]
    assert grant["spec"] == {
        "from": [{
            "group": "gateway.networking.k8s.io",
            "kind": "Gateway",
            "namespace": "platform-gateway",
        }],
        "to": [{
            "group": "",
            "kind": "Secret",
            "name": certificate["spec"]["secretName"],
        }],
    }
    gateway = render("${../../infrastructure/platform-gateway}")["Gateway"]
    listener, = (
        item for item in gateway["spec"]["listeners"] if item["name"] == "https-shores"
    )
    assert listener["protocol"] == "HTTPS" and listener["port"] == 443
    assert listener["hostname"] in certificate["spec"]["dnsNames"]
    assert listener["tls"] == {
        "mode": "Terminate",
        "certificateRefs": [{
            "kind": "Secret",
            "name": certificate["spec"]["secretName"],
            "namespace": certificate["metadata"]["namespace"],
        }],
    }
    assert listener["allowedRoutes"]["namespaces"] == {
        "from": "Selector",
        "selector": {"matchLabels": {
            "platform.example.org/gateway-access": "allowed",
            "kubernetes.io/metadata.name": certificate["metadata"]["namespace"],
        }},
    }
    route, = (
        resource for resource in render_all("${../../tenants/shores-of-ebaria/routes}")
        if resource["metadata"]["name"] == "shores-of-ebaria-website"
    )
    assert {
        "name": gateway["metadata"]["name"],
        "namespace": gateway["metadata"]["namespace"],
        "sectionName": listener["name"],
    } in route["spec"]["parentRefs"]
    PY
    touch "$out"
  '';
}
