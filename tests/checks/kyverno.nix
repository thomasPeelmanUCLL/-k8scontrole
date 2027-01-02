{ nixpkgs, system, ... }:

let
  pkgs = nixpkgs.legacyPackages.${system};
  python = pkgs.python3.withPackages (packages: [ packages.pyyaml ]);
  chart = pkgs.fetchurl {
    url = "https://github.com/kyverno/kyverno/releases/download/v1.20.0/kyverno-3.10.0.tgz";
    sha256 = "55961392dc0821eb367323f0e9585c061dd4407ef7ada921bd56ea1642c2a301";
  };
  cli = pkgs.fetchurl {
    url = "https://github.com/kyverno/kyverno/releases/download/v1.20.0/kyverno-cli_v1.20.0_linux_x86_64.tar.gz";
    sha256 = "06b8f3ca7b5626473be8fb4d343ad54ab84e317142766f72420e7d44b80942e2";
  };
in
{
  kyverno-audit = pkgs.runCommand "kyverno-audit" {
    nativeBuildInputs = [ pkgs.kubernetes-helm pkgs.kubectl python ];
  } ''
    tar -xzf ${cli} kyverno
    ./kyverno test ${../..}/tests/kyverno
    python - <<'PY'
    import json
    import pathlib
    import subprocess
    import tempfile
    import yaml

    root = pathlib.Path("${../..}")
    with (root / "clusters/flux/kyverno.yaml").open() as source:
        reconcilers = {
            item["metadata"]["name"]: item
            for item in yaml.safe_load_all(source)
        }
    controller = reconcilers["kyverno"]["spec"]
    policies = reconcilers["kyverno-policies"]["spec"]
    assert controller["dependsOn"] == [{"name": "infrastructure"}]
    assert controller["path"] == "./platform/kyverno/controller"
    assert controller["prune"] is False
    assert controller["healthChecks"] == [{
        "apiVersion": "helm.toolkit.fluxcd.io/v2", "kind": "HelmRelease",
        "name": "kyverno", "namespace": "kyverno",
    }]
    assert policies["dependsOn"] == [{"name": "kyverno"}]
    assert policies["path"] == "./platform/kyverno/policies"
    assert policies["prune"] is True
    for spec in (controller, policies):
        assert spec["sourceRef"] == {"kind": "GitRepository", "name": "flux-system"}

    rendered = list(yaml.safe_load_all(subprocess.check_output(
        ["kubectl", "kustomize", str(root / "platform/kyverno/controller")],
        text=True,
    )))
    release, = (item for item in rendered if item["kind"] == "HelmRelease")
    repository, = (item for item in rendered if item["kind"] == "HelmRepository")
    assert repository["spec"]["url"] == "https://kyverno.github.io/kyverno/"
    assert release["spec"]["chart"]["spec"]["version"] == "3.10.0"
    assert release["spec"]["chart"]["spec"]["sourceRef"] == {
        "kind": "HelmRepository", "name": "kyverno", "namespace": "flux-system",
    }

    with tempfile.TemporaryDirectory() as directory:
        values = pathlib.Path(directory) / "values.yaml"
        values.write_text(yaml.safe_dump(release["spec"]["values"]), encoding="utf-8")
        manifests = list(yaml.safe_load_all(subprocess.check_output([
            "helm", "template", "kyverno", "${chart}", "--namespace", "kyverno",
            "--values", str(values),
        ], text=True)))
    admission, = (
        item for item in manifests
        if item and item["kind"] == "Deployment"
        and item["metadata"]["name"] == "kyverno-admission-controller"
    )
    pod = admission["spec"]["template"]["spec"]
    assert admission["spec"]["replicas"] == 2
    affinity = pod["affinity"]
    terms = affinity["nodeAffinity"]["requiredDuringSchedulingIgnoredDuringExecution"]["nodeSelectorTerms"]
    assert terms == [{"matchExpressions": [{
        "key": "kubernetes.io/hostname", "operator": "In",
        "values": ["k8s-worker-1", "k8s-worker-2"],
    }]}]
    required = affinity["podAntiAffinity"]["requiredDuringSchedulingIgnoredDuringExecution"]
    assert required == [{
        "labelSelector": {"matchLabels": {
            "app.kubernetes.io/instance": "kyverno",
            "app.kubernetes.io/component": "admission-controller",
        }},
        "topologyKey": "kubernetes.io/hostname",
    }]
    args = pod["containers"][0]["args"]
    assert "--forceFailurePolicyIgnore=true" in args
    assert "--generateValidatingAdmissionPolicy=false" in args
    assert "--enablePolicyException=true" in args
    assert "--exceptionNamespace=kyverno" in args
    config, = (
        item for item in manifests
        if item and item["kind"] == "ConfigMap"
        and item["metadata"]["name"] == "kyverno"
    )
    assert config["data"]["enableDefaultRegistryMutation"] == "false"
    assert "[*/*,kube-system,*]" not in config["data"]["resourceFilters"]
    selectors = json.loads(config["data"]["webhooks"])["namespaceSelector"]["matchExpressions"]
    assert selectors == [{
        "key": "kubernetes.io/metadata.name", "operator": "NotIn",
        "values": ["kyverno"],
    }]

    actual = list(yaml.safe_load_all(subprocess.check_output(
        ["kubectl", "kustomize", str(root / "platform/kyverno/policies")],
        text=True,
    )))
    assert len(actual) == 9
    for policy in actual:
        assert policy["kind"] == "ValidatingPolicy"
        spec = policy["spec"]
        assert spec["validationActions"] == ["Audit"]
        assert spec["failurePolicy"] == "Ignore"
        assert spec["evaluation"]["background"]["enabled"] is True
        assert len(spec["validations"]) == 1
        resources = spec["matchConstraints"]["resourceRules"][0]["resources"]
        if policy["metadata"]["name"] == "namespace-restricted-pod-security":
            assert resources == ["namespaces"]
        else:
            assert resources == ["pods", "pods/ephemeralcontainers"]
    PY
    touch "$out"
  '';
}
