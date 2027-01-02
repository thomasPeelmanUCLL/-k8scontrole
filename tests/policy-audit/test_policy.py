import copy
import sys
import unittest

import celpy
import yaml


with open(sys.argv[1], encoding="utf-8") as source:
    resources = list(yaml.safe_load_all(source))


def container():
    return {
        "name": "app",
        "image": "example.org/team/app:v1",
        "securityContext": {
            "allowPrivilegeEscalation": False,
            "runAsNonRoot": True,
            "seccompProfile": {"type": "RuntimeDefault"},
        },
        "resources": {"requests": {"cpu": "100m", "memory": "64Mi"}},
        "readinessProbe": {"httpGet": {"path": "/", "port": 8080}},
    }


class PolicyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.policy, = (r for r in resources if r["kind"] == "ValidatingAdmissionPolicy")
        cls.binding, = (
            r for r in resources if r["kind"] == "ValidatingAdmissionPolicyBinding"
        )
        cls.environment = celpy.Environment()
        cls.variables = [
            (item["name"], cls.environment.program(
                cls.environment.compile(item["expression"])
            ))
            for item in cls.policy["spec"]["variables"]
        ]
        cls.rules = [
            cls.environment.program(cls.environment.compile(rule["expression"]))
            for rule in cls.policy["spec"]["validations"]
        ]

    def evaluate(self, index, spec):
        activation = {"object": celpy.json_to_cel({"spec": spec})}
        values = celpy.celtypes.MapType()
        for name, program in self.variables:
            values[celpy.celtypes.StringType(name)] = program.evaluate(activation)
        activation["variables"] = values
        result = self.rules[index].evaluate(activation)
        self.assertIsInstance(result, celpy.celtypes.BoolType)
        return bool(result)

    def test_binding_is_audit_only_and_matches_pod_admissions(self):
        spec = self.policy["spec"]
        rule, = spec["matchConstraints"]["resourceRules"]
        self.assertEqual(rule["apiGroups"], [""])
        self.assertEqual(rule["apiVersions"], ["v1"])
        self.assertEqual(set(rule["operations"]), {"CREATE", "UPDATE"})
        self.assertEqual(set(rule["resources"]), {"pods", "pods/ephemeralcontainers"})
        self.assertEqual(self.binding["spec"]["policyName"], self.policy["metadata"]["name"])
        self.assertEqual(set(self.binding["spec"]["validationActions"]), {"Warn", "Audit"})
        self.assertEqual(len(self.rules), 8)

    def test_each_rule_has_a_passing_and_failing_pod(self):
        for index in range(8):
            with self.subTest(rule=index):
                good = {"containers": [container()]}
                bad = copy.deepcopy(good)
                item = bad["containers"][0]
                if index == 0:
                    item["image"] = "example.org/team/app"
                elif index == 1:
                    item["image"] = "example.org/team/app:latest"
                elif index == 2:
                    item["securityContext"]["privileged"] = True
                elif index == 3:
                    item["securityContext"]["allowPrivilegeEscalation"] = True
                elif index == 4:
                    item["securityContext"]["runAsNonRoot"] = False
                elif index == 5:
                    item["securityContext"]["seccompProfile"]["type"] = "Unconfined"
                elif index == 6:
                    del item["resources"]["requests"]["memory"]
                else:
                    del item["readinessProbe"]
                self.assertTrue(self.evaluate(index, good))
                self.assertFalse(self.evaluate(index, bad))

    def test_init_and_ephemeral_containers_are_checked(self):
        for kind in ("initContainers", "ephemeralContainers"):
            for index in range(6):
                with self.subTest(kind=kind, rule=index):
                    pod = {"containers": [container()], kind: [container()]}
                    item = pod[kind][0]
                    if index == 0:
                        item["image"] = "untagged"
                    elif index == 1:
                        item["image"] = "app:latest"
                    elif index == 2:
                        item["securityContext"]["privileged"] = True
                    elif index == 3:
                        del item["securityContext"]["allowPrivilegeEscalation"]
                    elif index == 4:
                        item["securityContext"]["runAsNonRoot"] = False
                    else:
                        item["securityContext"]["seccompProfile"]["type"] = "Unconfined"
                    self.assertFalse(self.evaluate(index, pod))

        pod = {"containers": [container()], "initContainers": [container()]}
        del pod["initContainers"][0]["resources"]
        self.assertFalse(self.evaluate(6, pod))
        pod = {"containers": [container()], "ephemeralContainers": [container()]}
        del pod["ephemeralContainers"][0]["resources"]
        del pod["ephemeralContainers"][0]["readinessProbe"]
        self.assertTrue(self.evaluate(6, pod))
        self.assertTrue(self.evaluate(7, pod))

    def test_pod_security_defaults_and_container_override(self):
        item = container()
        del item["securityContext"]["runAsNonRoot"]
        del item["securityContext"]["seccompProfile"]
        pod = {
            "containers": [item],
            "securityContext": {
                "runAsNonRoot": True,
                "seccompProfile": {"type": "RuntimeDefault"},
            },
        }
        self.assertTrue(self.evaluate(4, pod))
        self.assertTrue(self.evaluate(5, pod))
        item["securityContext"]["runAsNonRoot"] = False
        item["securityContext"]["seccompProfile"] = {"type": "Unconfined"}
        self.assertFalse(self.evaluate(4, pod))
        self.assertFalse(self.evaluate(5, pod))

    def test_digest_and_registry_port(self):
        pod = {"containers": [container()]}
        for image in (
            "registry.example:5000/team/app:v1",
            "registry.example/team/app@sha256:" + "a" * 64,
        ):
            with self.subTest(image=image):
                pod["containers"][0]["image"] = image
                self.assertTrue(self.evaluate(0, pod))
                self.assertTrue(self.evaluate(1, pod))
        pod["containers"][0]["image"] = "registry.example:5000/team/app"
        self.assertFalse(self.evaluate(0, pod))
        pod["containers"][0]["image"] = "app:latest@sha256:" + "a" * 64
        self.assertTrue(self.evaluate(0, pod))
        self.assertFalse(self.evaluate(1, pod))

    def test_missing_security_context_is_not_a_cel_error(self):
        pod = {"containers": [container()]}
        del pod["containers"][0]["securityContext"]
        self.assertTrue(self.evaluate(2, pod))
        self.assertFalse(self.evaluate(3, pod))
        self.assertFalse(self.evaluate(4, pod))
        self.assertFalse(self.evaluate(5, pod))


if __name__ == "__main__":
    unittest.main(argv=[sys.argv[0]], verbosity=2)
