import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

import yaml


platform = pathlib.Path(sys.argv[1])
chart = sys.argv[2]


def render(path):
    output = subprocess.check_output(["kubectl", "kustomize", str(path)], text=True)
    return list(yaml.safe_load_all(output))


def one(resources, kind, name):
    result, = (
        resource for resource in resources
        if resource["kind"] == kind and resource["metadata"]["name"] == name
    )
    return result


class RadarTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.infrastructure = render(platform / "reconciliation" / "infrastructure")
        cls.apps = render(platform / "reconciliation" / "apps")
        cls.release = one(cls.apps, "HelmRelease", "radar")
        with tempfile.TemporaryDirectory() as directory:
            values = pathlib.Path(directory) / "values.json"
            values.write_text(json.dumps(cls.release["spec"]["values"]), encoding="utf-8")
            output = subprocess.check_output(
                ["helm", "template", "radar", chart, "--namespace", "radar",
                 "--values", str(values)],
                text=True,
            )
        cls.chart_resources = [r for r in yaml.safe_load_all(output) if r]

    def test_release_is_pinned_and_connected_to_the_source(self):
        spec = self.release["spec"]
        self.assertEqual(self.release["metadata"]["namespace"], "radar")
        self.assertEqual(spec["releaseName"], "radar")
        self.assertEqual(spec["chart"]["spec"], {
            "chart": "radar",
            "version": "1.25.1",
            "sourceRef": {"kind": "HelmRepository", "name": "radar",
                          "namespace": "flux-system"},
        })
        repository = one(self.infrastructure, "HelmRepository", "radar")
        self.assertEqual(repository["spec"]["type"], "oci")
        self.assertEqual(repository["spec"]["url"], "oci://ghcr.io/skyhook-io/charts")
        one(self.infrastructure, "Namespace", "radar")

    def test_network_is_isolated_before_the_release(self):
        ingress = one(self.infrastructure, "NetworkPolicy", "radar-deny-ingress")["spec"]
        egress = one(self.infrastructure, "CiliumNetworkPolicy", "radar-api-egress")["spec"]
        selector = {
            "app.kubernetes.io/name": "radar",
            "app.kubernetes.io/instance": "radar",
        }
        self.assertEqual(ingress["podSelector"]["matchLabels"], selector)
        self.assertEqual(ingress["policyTypes"], ["Ingress"])
        self.assertEqual(ingress["ingress"], [])
        self.assertEqual(egress["endpointSelector"]["matchLabels"], selector)
        self.assertEqual(egress["egress"], [{"toEntities": ["kube-apiserver"]}])
        deployment = one(self.chart_resources, "Deployment", "radar")
        labels = deployment["spec"]["template"]["metadata"]["labels"]
        for key, value in selector.items():
            self.assertEqual(labels[key], value)
        service = one(self.chart_resources, "Service", "radar")
        self.assertEqual(service["spec"]["type"], "ClusterIP")
        self.assertFalse(any(r["kind"] in {"Ingress", "HTTPRoute"}
                             for r in self.chart_resources))

    def test_rendered_deployment_disables_writes_and_outbound_features(self):
        deployment = one(self.chart_resources, "Deployment", "radar")
        pod = deployment["spec"]["template"]["spec"]
        app, = (c for c in pod["containers"] if c["name"] == "radar")
        self.assertEqual(app["image"], "ghcr.io/skyhook-io/radar:1.25.1")
        for arg in ("--disable-exec", "--disable-helm-write", "--disable-self-upgrade"):
            self.assertIn(arg, app["args"])
        env = {item["name"]: item.get("value") for item in app["env"]}
        self.assertEqual(env["RADAR_DISABLE_VERSION_CHECK"], "1")
        self.assertEqual(env["RADAR_USAGE_REPORTING"], "off")
        self.assertEqual(env["RADAR_CLOUD_FUNNEL"], "off")
        self.assertEqual(env["RADAR_POLL"], "off")
        self.assertIn("--no-mcp", app["args"])

    def test_rendered_roles_do_not_grant_secrets_or_workload_writes(self):
        roles = [r for r in self.chart_resources if r["kind"] in ("Role", "ClusterRole")]
        self.assertTrue(roles)
        for role in roles:
            for rule in role.get("rules", []):
                verbs = set(rule["verbs"])
                groups = set(rule["apiGroups"])
                resources = set(rule["resources"])
                self.assertFalse(verbs & {"*", "update", "patch", "delete", "deletecollection",
                                          "impersonate", "bind", "escalate"},
                                 (role["metadata"]["name"], rule))
                if "create" in verbs:
                    self.assertEqual(groups, {"authorization.k8s.io"})
                    self.assertEqual(resources, {"selfsubjectaccessreviews"})
                    self.assertEqual(verbs, {"create"})
                self.assertFalse("secrets" in resources or "nodes/proxy" in resources
                                 or "pods/exec" in resources or "pods/portforward" in resources,
                                 (role["metadata"]["name"], rule))
                self.assertFalse("*" in resources and ("" in groups or "*" in groups),
                                 (role["metadata"]["name"], rule))

        cluster_role = one(self.chart_resources, "ClusterRole", "radar")
        groups = {group for rule in cluster_role["rules"] for group in rule["apiGroups"]}
        self.assertIn("cert-manager.io", groups)
        self.assertIn("acme.cert-manager.io", groups)
        self.assertIn("kustomize.toolkit.fluxcd.io", groups)
        self.assertIn("helm.toolkit.fluxcd.io", groups)


if __name__ == "__main__":
    unittest.main(argv=[sys.argv[0]], verbosity=2)
