{ nixpkgs, system, ... }:

let
  pkgs = nixpkgs.legacyPackages.${system};
  python = pkgs.python3.withPackages (packages: [ packages.pyyaml ]);
in
{
  shores-namespace-protection = pkgs.runCommand "shores-namespace-protection" {
    nativeBuildInputs = [ pkgs.kubectl python ];
  } ''
    python - <<'PY'
    import pathlib
    import shutil
    import subprocess
    import tempfile
    import yaml

    rendered = subprocess.check_output(
        ["kubectl", "kustomize", "${../../apps}"], text=True
    )
    resources = list(yaml.safe_load_all(rendered))
    kustomization, = (
        resource for resource in resources
        if resource["kind"] == "Kustomization"
        and resource["apiVersion"] == "kustomize.toolkit.fluxcd.io/v1"
        and resource["metadata"]["name"] == "shores-of-ebaria"
    )
    spec = kustomization["spec"]
    assert spec["prune"] is False
    assert spec["path"] == "./tenants/shores-of-ebaria/k8s"
    assert spec["sourceRef"] == {"kind": "GitRepository", "name": "flux-system"}
    assert spec["dependsOn"] == [{"name": "infrastructure"}]
    assert spec["targetNamespace"] == "shores-of-ebaria"
    assert spec["serviceAccountName"] == "shores-of-ebaria-reconciler"
    patches = spec["patches"]
    assert [yaml.safe_load(patch["patch"]) for patch in patches] == [
        {
            "$patch": "delete",
            "apiVersion": "v1",
            "kind": "Namespace",
            "metadata": {"name": "shores-of-ebaria"},
        },
        {
            "$patch": "delete",
            "apiVersion": "networking.k8s.io/v1",
            "kind": "Ingress",
            "metadata": {
                "name": "shores-of-ebaria-website-ingress",
                "namespace": "shores-of-ebaria",
            },
        },
    ]

    routes, = (
        resource for resource in resources
        if resource["kind"] == "Kustomization"
        and resource["apiVersion"] == "kustomize.toolkit.fluxcd.io/v1"
        and resource["metadata"]["name"] == "shores-of-ebaria-routes"
    )
    route_spec = routes["spec"]
    assert route_spec["sourceRef"] == {
        "kind": "GitRepository", "name": "flux-system"
    }
    assert route_spec["path"] == "./tenants/shores-of-ebaria/routes"
    assert route_spec["targetNamespace"] == "shores-of-ebaria"
    assert route_spec["serviceAccountName"] == "shores-of-ebaria-route-reconciler"
    assert route_spec["prune"] is False
    assert route_spec["suspend"] is False
    assert route_spec["dependsOn"] == [
        {"name": "infrastructure"}, {"name": "platform-gateway"}
    ]

    tenant_resources = list(yaml.safe_load_all(subprocess.check_output(
        ["kubectl", "kustomize", "${../../tenants/shores-of-ebaria/routes}"], text=True
    )))
    assert len(tenant_resources) == 1
    tenant_routes = {resource["metadata"]["name"]: resource for resource in tenant_resources}
    assert tenant_routes["shores-of-ebaria-website"] == {
        "apiVersion": "gateway.networking.k8s.io/v1",
        "kind": "HTTPRoute",
        "metadata": {
            "name": "shores-of-ebaria-website",
            "namespace": "shores-of-ebaria",
        },
        "spec": {
            "parentRefs": [
                {
                    "name": "shared", "namespace": "platform-gateway",
                    "sectionName": "http",
                },
                {
                    "name": "shared", "namespace": "platform-gateway",
                    "sectionName": "https-shores",
                },
            ],
            "hostnames": ["shores-of-ebaria.tenants.iswleuven.be"],
            "rules": [{
                "matches": [{"path": {"type": "PathPrefix", "value": "/"}}],
                "backendRefs": [{
                    "name": "shores-of-ebaria-website", "port": 80,
                }],
            }],
        },
    }
    with tempfile.TemporaryDirectory() as directory:
        path = pathlib.Path(directory)
        shutil.copytree("${../../tenants/shores-of-ebaria/k8s}", path / "k8s")
        (path / "kustomization.yaml").write_text(yaml.safe_dump({
            "apiVersion": "kustomize.config.k8s.io/v1beta1",
            "kind": "Kustomization",
            "namespace": spec["targetNamespace"],
            "resources": ["k8s"],
            "patches": patches,
        }))
        application = list(yaml.safe_load_all(subprocess.check_output(
            ["kubectl", "kustomize", str(path)], text=True
        )))
    actual_application = {resource["kind"]: resource for resource in application}
    assert len(application) == 2
    assert set(actual_application) == {"Deployment", "Service"}
    for kind, filename in (
        ("Deployment", "deployment.yaml"), ("Service", "service.yaml")
    ):
        with open("${../../tenants/shores-of-ebaria/k8s}" + "/" + filename) as file:
            assert actual_application[kind] == yaml.safe_load(file)

    infrastructure = list(yaml.safe_load_all(subprocess.check_output(
        ["kubectl", "kustomize", "${../../infrastructure}"], text=True
    )))
    platform_namespace, = (
        resource for resource in infrastructure
        if resource["kind"] == "Namespace"
        and resource["metadata"]["name"] == "shores-of-ebaria"
    )
    labels = platform_namespace["metadata"]["labels"]
    assert labels["kustomize.toolkit.fluxcd.io/prune"] == "disabled"
    assert labels["platform.example.org/gateway-access"] == "allowed"

    platform_ingress, = (
        resource for resource in infrastructure
        if resource["kind"] == "Ingress"
        and resource["metadata"]["name"] == "shores-of-ebaria-website-ingress"
        and resource["metadata"].get("namespace") == "shores-of-ebaria"
    )
    assert platform_ingress["metadata"]["labels"][
        "kustomize.toolkit.fluxcd.io/prune"
    ] == "disabled"
    assert platform_ingress["spec"] == {
        "ingressClassName": "nginx",
        "rules": [{
            "host": "shores-of-ebaria.dev",
            "http": {"paths": [{
                "path": "/",
                "pathType": "Prefix",
                "backend": {"service": {
                    "name": "shores-of-ebaria-website", "port": {"number": 80}
                }},
            }]},
        }],
    }

    reconciler = "shores-of-ebaria-reconciler"
    account, = (
        resource for resource in infrastructure
        if resource["kind"] == "ServiceAccount"
        and resource["metadata"]["name"] == reconciler
        and resource["metadata"].get("namespace") == "flux-system"
    )
    assert account["automountServiceAccountToken"] is False
    role, = (
        resource for resource in infrastructure
        if resource["kind"] == "Role"
        and resource["metadata"]["name"] == reconciler
        and resource["metadata"].get("namespace") == "shores-of-ebaria"
    )
    assert len(role["rules"]) == 3
    for rule, group, resource in zip(
        role["rules"][:2], ("", "apps"), ("services", "deployments")
    ):
        assert rule == {
            "apiGroups": [group],
            "resources": [resource],
            "verbs": ["get", "list", "watch", "create", "patch"],
        }
    assert role["rules"][2] == {
        "apiGroups": ["apps"], "resources": ["replicasets"], "verbs": ["list"]
    }
    binding, = (
        resource for resource in infrastructure
        if resource["kind"] == "RoleBinding"
        and resource["metadata"]["name"] == reconciler
        and resource["metadata"].get("namespace") == "shores-of-ebaria"
    )
    assert binding["roleRef"] == {
        "apiGroup": "rbac.authorization.k8s.io", "kind": "Role", "name": reconciler
    }
    subject = {"kind": "ServiceAccount", "name": reconciler, "namespace": "flux-system"}
    assert binding["subjects"] == [subject]
    assert [
        resource for resource in infrastructure
        if resource["kind"] in {"RoleBinding", "ClusterRoleBinding"}
        and subject in resource.get("subjects", [])
    ] == [binding]

    author = "gateway-route-author"
    author_account, = (
        resource for resource in infrastructure
        if resource["kind"] == "ServiceAccount"
        and resource["metadata"]["name"] == author
        and resource["metadata"].get("namespace") == "shores-of-ebaria"
    )
    assert author_account["automountServiceAccountToken"] is False
    author_role, = (
        resource for resource in infrastructure
        if resource["kind"] == "Role"
        and resource["metadata"]["name"] == author
        and resource["metadata"].get("namespace") == "shores-of-ebaria"
    )
    assert author_role["rules"] == [{
        "apiGroups": ["gateway.networking.k8s.io"],
        "resources": ["httproutes"],
        "verbs": ["get", "list", "watch", "create", "update", "patch", "delete"],
    }]
    author_binding, = (
        resource for resource in infrastructure
        if resource["kind"] == "RoleBinding"
        and resource["metadata"]["name"] == author
        and resource["metadata"].get("namespace") == "shores-of-ebaria"
    )
    assert author_binding["roleRef"] == {
        "apiGroup": "rbac.authorization.k8s.io", "kind": "Role", "name": author
    }
    author_subject = {
        "kind": "ServiceAccount", "name": author, "namespace": "shores-of-ebaria"
    }
    assert author_binding["subjects"] == [author_subject]
    assert [
        resource for resource in infrastructure
        if resource["kind"] in {"RoleBinding", "ClusterRoleBinding"}
        and author_subject in resource.get("subjects", [])
    ] == [author_binding]

    route_reconciler = "shores-of-ebaria-route-reconciler"
    route_account, = (
        resource for resource in infrastructure
        if resource["kind"] == "ServiceAccount"
        and resource["metadata"]["name"] == route_reconciler
        and resource["metadata"].get("namespace") == "flux-system"
    )
    assert route_account["automountServiceAccountToken"] is False
    route_role, = (
        resource for resource in infrastructure
        if resource["kind"] == "Role"
        and resource["metadata"]["name"] == route_reconciler
        and resource["metadata"].get("namespace") == "shores-of-ebaria"
    )
    assert route_role["rules"] == [{
        "apiGroups": ["gateway.networking.k8s.io"],
        "resources": ["httproutes"],
        "verbs": ["get", "list", "watch", "create", "patch"],
    }]
    route_binding, = (
        resource for resource in infrastructure
        if resource["kind"] == "RoleBinding"
        and resource["metadata"]["name"] == route_reconciler
        and resource["metadata"].get("namespace") == "shores-of-ebaria"
    )
    assert route_binding["roleRef"] == {
        "apiGroup": "rbac.authorization.k8s.io",
        "kind": "Role",
        "name": route_reconciler,
    }
    route_subject = {
        "kind": "ServiceAccount",
        "name": route_reconciler,
        "namespace": "flux-system",
    }
    assert route_binding["subjects"] == [route_subject]
    assert [
        resource for resource in infrastructure
        if resource["kind"] in {"RoleBinding", "ClusterRoleBinding"}
        and route_subject in resource.get("subjects", [])
    ] == [route_binding]

    with open("${../../clusters/lab/apps.yaml}") as file:
        apps_parent = yaml.safe_load(file)
    with open("${../../clusters/lab/infrastructure.yaml}") as file:
        infrastructure_parent = yaml.safe_load(file)
    assert apps_parent["spec"]["dependsOn"] == [{"name": "infrastructure"}]
    assert apps_parent["spec"]["path"] == "./platform/reconciliation/apps"
    assert infrastructure_parent["spec"]["path"] == "./platform/reconciliation/infrastructure"
    assert infrastructure_parent["spec"]["prune"] is True
    assert infrastructure_parent["spec"]["sourceRef"] == {
        "kind": "GitRepository", "name": "flux-system"
    }

    for existing_labels in ({}, {"existing": "preserved"}):
        namespace = {
            "apiVersion": "v1",
            "kind": "Namespace",
            "metadata": {"name": "shores-of-ebaria"},
        }
        if existing_labels:
            namespace["metadata"]["labels"] = existing_labels
        other_namespace = {
            "apiVersion": "v1",
            "kind": "Namespace",
            "metadata": {"name": "shores-of-ebaria-extra"},
        }
        service = {
            "apiVersion": "v1",
            "kind": "Service",
            "metadata": {"name": "website", "namespace": "shores-of-ebaria"},
            "spec": {"ports": [{"port": 80}]},
        }
        ingress = {
            "apiVersion": "networking.k8s.io/v1",
            "kind": "Ingress",
            "metadata": {
                "name": "shores-of-ebaria-website-ingress",
                "namespace": "shores-of-ebaria",
            },
            "spec": {"ingressClassName": "nginx"},
        }
        other_ingress = {
            "apiVersion": "networking.k8s.io/v1",
            "kind": "Ingress",
            "metadata": {"name": "other", "namespace": "shores-of-ebaria"},
            "spec": {"ingressClassName": "nginx"},
        }
        fixture = [namespace, other_namespace, service, ingress, other_ingress]
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory)
            (path / "resources.yaml").write_text(yaml.safe_dump_all(fixture))
            (path / "kustomization.yaml").write_text(yaml.safe_dump({
                "apiVersion": "kustomize.config.k8s.io/v1beta1",
                "kind": "Kustomization",
                "namespace": spec["targetNamespace"],
                "resources": ["resources.yaml"],
                "patches": patches,
            }))
            result = subprocess.check_output(
                ["kubectl", "kustomize", str(path)], text=True
            )
        actual = {
            (item["kind"], item["metadata"]["name"]): item
            for item in yaml.safe_load_all(result)
        }
        assert actual == {
            ("Namespace", "shores-of-ebaria"): {
                "apiVersion": "v1",
                "kind": "Namespace",
                "metadata": {"name": "shores-of-ebaria"},
            },
            ("Service", "website"): service,
            ("Ingress", "other"): other_ingress,
        }, actual
    PY
    touch "$out"
  '';
  parallel-platform-layout = pkgs.runCommand "parallel-platform-layout" {
    nativeBuildInputs = [ pkgs.kubectl python ];
  } ''
    python - <<'PY'
    import pathlib
    import subprocess
    import yaml

    platform = pathlib.Path("${../../platform}")
    pairs = [
        ("${../../infrastructure}", platform / "reconciliation/infrastructure"),
        ("${../../apps}", platform / "reconciliation/apps"),
        ("${../../infrastructure/platform-gateway}", platform / "gateway/configuration"),
        ("${../../infrastructure/platform-gateway-tls}", platform / "gateway/tls-staging"),
        (
            "${../../infrastructure/platform-gateway-tls-production}",
            platform / "gateway/tls-production",
        ),
    ]

    def render(path):
        output = subprocess.check_output(
            ["kubectl", "kustomize", str(path)], text=True
        )
        result = {}
        for resource in yaml.safe_load_all(output):
            metadata = resource["metadata"]
            identity = (
                resource["apiVersion"],
                resource["kind"],
                metadata.get("namespace", ""),
                metadata["name"],
            )
            assert identity not in result, identity
            result[identity] = resource
        return result

    for existing, proposed in pairs:
        assert render(existing) == render(proposed), (existing, proposed)

    existing = pathlib.Path("${../../clusters/lab}")
    proposed = pathlib.Path("${../../clusters/flux}")
    existing_files = {p.relative_to(existing) for p in existing.rglob("*") if p.is_file()}
    proposed_files = {p.relative_to(proposed) for p in proposed.rglob("*") if p.is_file()}
    assert existing_files == proposed_files
    for path in existing_files:
        assert (existing / path).read_bytes() == (proposed / path).read_bytes(), path
    with (existing / "flux-system/gotk-sync.yaml").open() as file:
        source, bootstrap = yaml.safe_load_all(file)
    assert source["kind"] == "GitRepository"
    assert bootstrap["kind"] == "Kustomization"
    assert bootstrap["metadata"]["name"] == "flux-system"
    assert bootstrap["spec"]["path"] == "./clusters/flux"
    assert bootstrap["spec"]["prune"] is True
    assert bootstrap["spec"]["sourceRef"] == {
        "kind": "GitRepository", "name": "flux-system",
    }
    with (existing / "gateway-api.yaml").open() as file:
        gateway, = (
            item for item in yaml.safe_load_all(file)
            if item["kind"] == "Kustomization"
            and item["metadata"]["name"] == "platform-gateway"
        )
    assert gateway["spec"]["path"] == "./platform/gateway/configuration"
    PY
    touch "$out"
  '';
  headlamp-crd-access = pkgs.runCommand "headlamp-crd-access" {
    nativeBuildInputs = [ pkgs.kubectl python ];
  } ''
    python - <<'PY'
    import subprocess
    import yaml

    resources = list(yaml.safe_load_all(subprocess.check_output(
        ["kubectl", "kustomize", "${../../apps}"], text=True
    )))
    namespace, = (
        item for item in resources
        if item["kind"] == "Namespace" and item["metadata"]["name"] == "headlamp"
    )
    account, = (
        item for item in resources
        if item["kind"] == "ServiceAccount"
        and item["metadata"]["name"] == "headlamp"
        and item["metadata"]["namespace"] == "headlamp"
    )
    assert account["metadata"]["annotations"]["helm.sh/resource-policy"] == "keep"
    view_binding, = (
        item for item in resources
        if item["kind"] == "ClusterRoleBinding"
        and item["metadata"]["name"] == "headlamp-admin"
    )
    assert view_binding["metadata"]["annotations"]["helm.sh/resource-policy"] == "keep"
    assert view_binding["roleRef"] == {
        "apiGroup": "rbac.authorization.k8s.io", "kind": "ClusterRole", "name": "view",
    }
    assert view_binding["subjects"] == [{
        "kind": "ServiceAccount", "name": "headlamp", "namespace": "headlamp",
    }]
    assert not [
        item for item in resources
        if item["kind"] == "HelmRelease"
        and item["metadata"]["name"] == "headlamp"
        and item["metadata"]["namespace"] == "headlamp"
    ]
    assert not [
        item for item in resources
        if item["kind"] == "Ingress"
        and item["metadata"]["name"] == "headlamp"
        and item["metadata"]["namespace"] == "headlamp"
    ]
    repository, = (
        item for item in resources
        if item["kind"] == "HelmRepository"
        and item["metadata"]["name"] == "headlamp"
        and item["metadata"]["namespace"] == "flux-system"
    )
    role, = (
        item for item in resources
        if item["kind"] == "ClusterRole"
        and item["metadata"]["name"] == "headlamp-crd-reader"
    )
    assert role["rules"] == [{
        "apiGroups": ["apiextensions.k8s.io"],
        "resources": ["customresourcedefinitions"],
        "verbs": ["get", "list", "watch"],
    }]
    binding, = (
        item for item in resources
        if item["kind"] == "ClusterRoleBinding"
        and item["metadata"]["name"] == "headlamp-crd-reader"
    )
    assert binding["roleRef"] == {
        "apiGroup": "rbac.authorization.k8s.io",
        "kind": "ClusterRole",
        "name": "headlamp-crd-reader",
    }
    assert binding["subjects"] == [{
        "kind": "ServiceAccount", "name": "headlamp", "namespace": "headlamp",
    }]
    admin_binding, = (
        item for item in resources
        if item["kind"] == "ClusterRoleBinding"
        and item["metadata"]["name"] == "headlamp-cluster-admin"
    )
    assert admin_binding["roleRef"] == {
        "apiGroup": "rbac.authorization.k8s.io",
        "kind": "ClusterRole",
        "name": "cluster-admin",
    }
    assert admin_binding["subjects"] == [{
        "kind": "ServiceAccount", "name": "headlamp", "namespace": "headlamp",
    }]
    PY
    touch "$out"
  '';
  monitoring-kubelet-proxy = pkgs.runCommand "monitoring-kubelet-proxy" {
    nativeBuildInputs = [ pkgs.kubectl pkgs.prometheus python ];
  } ''
    python - <<'PY'
    import os
    import pathlib
    import subprocess
    import yaml

    resources = list(yaml.safe_load_all(subprocess.check_output(
        ["kubectl", "kustomize", "${../../apps}"], text=True
    )))
    release, = (
        item for item in resources
        if item["kind"] == "HelmRelease"
        and item["metadata"]["name"] == "monitoring"
    )
    values = release["spec"]["values"]
    assert values["kubelet"]["serviceMonitor"]["enabled"] is False
    prometheus = values["prometheus"]
    assert prometheus["additionalRulesForClusterRole"] == [{
        "apiGroups": [""], "resources": ["nodes/proxy"], "verbs": ["get"],
    }]
    scrapes = prometheus["prometheusSpec"]["additionalScrapeConfigs"]
    paths = {
        "kubelet-api-proxy": "/metrics",
        "kubelet-cadvisor-api-proxy": "/metrics/cadvisor",
        "kubelet-probes-api-proxy": "/metrics/probes",
    }
    assert len(scrapes) == len(paths)
    for scrape in scrapes:
        path = paths[scrape["job_name"]]
        assert scrape["scheme"] == "https"
        assert scrape["kubernetes_sd_configs"] == [{"role": "node"}]
        assert scrape["authorization"]["credentials_file"] == (
            "/var/run/secrets/kubernetes.io/serviceaccount/token"
        )
        assert scrape["tls_config"] == {
            "ca_file": "/var/run/secrets/kubernetes.io/serviceaccount/ca.crt"
        }
        relabel = {item["target_label"]: item for item in scrape["relabel_configs"]}
        assert relabel["instance"]["source_labels"] == ["__meta_kubernetes_node_name"]
        assert relabel["__metrics_path__"]["source_labels"] == [
            "__meta_kubernetes_node_name"
        ]
        assert relabel["__metrics_path__"]["replacement"].replace(
            "$" + "{1}", "k8s-worker-2"
        ) == "/api/v1/nodes/k8s-worker-2/proxy" + path
        assert relabel["__address__"]["replacement"] == "kubernetes.default.svc:443"
        assert relabel["job"]["replacement"] == "kubelet"
        assert relabel["metrics_path"]["replacement"] == path
    config = pathlib.Path(os.environ["TMPDIR"]) / "proxy-scrape.yaml"
    config.write_text(yaml.safe_dump({"scrape_configs": scrapes}))
    PY
    promtool check config --syntax-only "$TMPDIR/proxy-scrape.yaml"
    touch "$out"
  '';
}
