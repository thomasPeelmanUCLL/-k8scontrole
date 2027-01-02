import contextlib
import io
import ssl
import subprocess
import unittest
from unittest.mock import patch

import smoke


def conditions(*names, generation=None):
    result = [{"type": name, "status": "True"} for name in names]
    if generation is not None:
        for item in result:
            item["observedGeneration"] = generation
    return result


def cluster_responses():
    generation = 3
    return {
        ("get", "nodes"): {"items": [
            {"metadata": {"name": name}, "status": {"conditions": conditions("Ready")}}
            for name in smoke.NODES
        ]},
        ("-n", "kube-system", "get", "configmap", "cilium-config"): {
            "data": {"kube-proxy-replacement": "true"},
        },
        ("-n", "kube-system", "get", "pods", "-l", "k8s-app=cilium"): {"items": [
            {"metadata": {"name": f"cilium-{name}"},
             "spec": {"nodeName": name},
             "status": {"phase": "Running", "conditions": conditions("Ready")}}
            for name in smoke.NODES
        ]},
        ("-n", "platform-gateway", "get", "gateway", "shared"): {
            "metadata": {"generation": generation},
            "status": {
                "addresses": [{"value": smoke.GATEWAY_IP}],
                "conditions": conditions("Accepted", "Programmed", generation=generation),
                "listeners": [
                    {"name": name,
                     "conditions": conditions("Accepted", "Programmed", "ResolvedRefs",
                                              generation=generation)}
                    for name in ("http", "https-shores", "tcp", "udp")
                ],
            },
        },
        ("-n", "shores-of-ebaria", "get", "httproute", "shores-of-ebaria-website"): {
            "metadata": {"generation": generation},
            "status": {"parents": [
                {"controllerName": "io.cilium/gateway-controller",
                 "parentRef": {"name": "shared", "namespace": "platform-gateway",
                               "sectionName": section},
                 "conditions": conditions("Accepted", "ResolvedRefs", generation=generation)}
                for section in ("http", "https-shores")
            ]},
        },
        ("-n", "shores-of-ebaria", "get", "issuer", "letsencrypt-production"): {
            "status": {"conditions": conditions("Ready")},
        },
        ("-n", "shores-of-ebaria", "get", "certificate", "shores-of-ebaria-production"): {
            "status": {"conditions": conditions("Ready")},
        },
    }


class ClusterTests(unittest.TestCase):
    def setUp(self):
        self.responses = cluster_responses()

    def run_cluster(self, cilium_status="KubeProxyReplacement: True\n"):
        with (patch.object(smoke, "kubectl", side_effect=lambda *args: self.responses[args]),
              patch.object(smoke, "command", return_value=cilium_status) as execute,
              contextlib.redirect_stdout(io.StringIO())):
            smoke.cluster()
        return execute

    def test_healthy_cluster_checks_every_cilium_agent(self):
        execute = self.run_cluster()
        self.assertEqual(execute.call_count, 5)

    def test_missing_node_and_disabled_cilium_fail(self):
        self.responses[("get", "nodes")]["items"].pop()
        with self.assertRaisesRegex(smoke.SmokeError, "Nodes missing"):
            self.run_cluster()
        self.responses = cluster_responses()
        with self.assertRaisesRegex(smoke.SmokeError, "did not report"):
            self.run_cluster("KubeProxyReplacement: False\n")

    def test_stale_listener_and_unready_certificate_fail(self):
        gateway = self.responses[("-n", "platform-gateway", "get", "gateway", "shared")]
        gateway["status"]["listeners"][0]["conditions"][0]["observedGeneration"] = 2
        with self.assertRaisesRegex(smoke.SmokeError, "listener http"):
            self.run_cluster()
        self.responses = cluster_responses()
        cert = self.responses[("-n", "shores-of-ebaria", "get", "certificate",
                               "shores-of-ebaria-production")]
        cert["status"]["conditions"][0]["status"] = "False"
        with self.assertRaisesRegex(smoke.SmokeError, "certificate"):
            self.run_cluster()

    def test_unaccepted_route_cannot_pass_on_other_parent(self):
        route = self.responses[("-n", "shores-of-ebaria", "get", "httproute",
                                "shores-of-ebaria-website")]
        route["status"]["parents"][1]["conditions"][0]["status"] = "False"
        with self.assertRaisesRegex(smoke.SmokeError, "https-shores"):
            self.run_cluster()


class RouterTests(unittest.TestCase):
    def setUp(self):
        self.summary = "\n".join(
            f"{ip} 4 64513 96 94 6 0 0 00:00:47 1 0 N/A"
            for ip in smoke.NODES.values()
        )
        self.route = f"{smoke.GATEWAY_IP} nhid 106 metric 20\n" + "".join(
            f"    nexthop via {ip} dev ens3 weight 1\n" for ip in smoke.NODES.values()
        )

    def run_router(self):
        def fake_command(*args):
            return self.summary if args[0] == "vtysh" else self.route
        with (patch.object(smoke, "command", side_effect=fake_command),
              contextlib.redirect_stdout(io.StringIO())):
            smoke.router()

    def test_five_peers_and_next_hops_pass(self):
        self.run_router()

    def test_down_peer_and_missing_hop_fail(self):
        self.summary = self.summary.replace("00:00:47 1 0 N/A", "00:00:47 Idle 0 N/A", 1)
        with self.assertRaisesRegex(smoke.SmokeError, "not established"):
            self.run_router()
        self.setUp()
        self.route = self.route.replace("    nexthop via 10.1.1.71 dev ens3 weight 1\n", "")
        with self.assertRaisesRegex(smoke.SmokeError, "missing next hops"):
            self.run_router()

    def test_unrelated_route_cannot_supply_a_missing_hop(self):
        self.route = self.route.replace("    nexthop via 10.1.1.71 dev ens3 weight 1\n", "")
        self.route += "198.18.0.2 via 10.1.1.71 dev ens3\n"
        with self.assertRaisesRegex(smoke.SmokeError, "missing next hops"):
            self.run_router()


class ExternalTests(unittest.TestCase):
    def test_default_tls_verifies_certificates_and_hostname(self):
        connection = smoke.IPv6HTTPSConnection(smoke.HOSTNAME, timeout=10)
        self.assertEqual(connection._context.verify_mode, ssl.CERT_REQUIRED)
        self.assertTrue(connection._context.check_hostname)
        connection.close()

    def test_http_failure_is_reported(self):
        with (patch.object(smoke, "IPv6HTTPSConnection") as factory,
              contextlib.redirect_stdout(io.StringIO())):
            factory.return_value.getresponse.return_value.status = 503
            with self.assertRaisesRegex(smoke.SmokeError, "HTTP 503"):
                smoke.external()
            factory.return_value.close.assert_called_once()

    def test_bad_json_is_reported(self):
        with patch.object(smoke, "command", return_value="{"):
            with self.assertRaisesRegex(smoke.SmokeError, "invalid JSON"):
                smoke.kubectl("get", "nodes")

    def test_command_failure_is_reported(self):
        result = subprocess.CompletedProcess(["kubectl"], 1, "", "permission denied")
        with patch.object(smoke.subprocess, "run", return_value=result):
            with self.assertRaisesRegex(smoke.SmokeError, "permission denied"):
                smoke.command("kubectl", "get", "nodes")


if __name__ == "__main__":
    unittest.main()
