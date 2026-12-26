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
    import copy
    import pathlib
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
    assert spec["path"] == "./k8s"
    patches = spec["patches"]
    assert len(patches) == 1
    assert patches[0]["target"] == {
        "version": "v1", "kind": "Namespace", "name": "shores-of-ebaria"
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
            "metadata": {"name": "website", "namespace": "shores-of-ebaria"},
            "spec": {"ingressClassName": "nginx"},
        }
        fixture = [namespace, other_namespace, service, ingress]
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory)
            (path / "resources.yaml").write_text(yaml.safe_dump_all(fixture))
            (path / "kustomization.yaml").write_text(yaml.safe_dump({
                "apiVersion": "kustomize.config.k8s.io/v1beta1",
                "kind": "Kustomization",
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
        expected_namespace = copy.deepcopy(namespace)
        expected_namespace["metadata"].setdefault("labels", {})[
            "kustomize.toolkit.fluxcd.io/prune"
        ] = "disabled"
        assert actual == {
            ("Namespace", "shores-of-ebaria"): expected_namespace,
            ("Namespace", "shores-of-ebaria-extra"): other_namespace,
            ("Service", "website"): service,
            ("Ingress", "website"): ingress,
        }
    PY
    touch "$out"
  '';
}
