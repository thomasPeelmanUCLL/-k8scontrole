#!/usr/bin/env python3
import argparse
import http.client
import json
import re
import socket
import subprocess
import sys


NODES = {
    "k8s-control-1": "10.1.1.237",
    "k8s-control-2": "10.1.1.178",
    "k8s-control-3": "10.1.1.141",
    "k8s-worker-1": "10.1.1.71",
    "k8s-worker-2": "10.1.1.154",
}
GATEWAY_IP = "198.18.0.1"
HOSTNAME = "shores-of-ebaria.tenants.iswleuven.be"
NODE_ASN = 64513


class SmokeError(Exception):
    pass


def require(condition, message):
    if not condition:
        raise SmokeError(message)


def command(*args):
    try:
        result = subprocess.run(
            args, capture_output=True, text=True, timeout=30, check=False
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise SmokeError(f"{args[0]} could not run: {exc}") from exc
    if result.returncode:
        raise SmokeError(
            f"{' '.join(args)} failed ({result.returncode}): {result.stderr.strip()}"
        )
    return result.stdout


def kubectl(*args):
    output = command("kubectl", "--request-timeout=10s", *args, "-o", "json")
    try:
        return json.loads(output)
    except json.JSONDecodeError as exc:
        raise SmokeError(f"kubectl returned invalid JSON: {exc}") from exc


def has_condition(conditions, kind, generation=None):
    return any(
        condition.get("type") == kind
        and condition.get("status") == "True"
        and (generation is None or condition.get("observedGeneration") == generation)
        for condition in conditions
    )


def cluster():
    nodes = kubectl("get", "nodes")["items"]
    ready = {
        node["metadata"]["name"]
        for node in nodes
        if has_condition(node.get("status", {}).get("conditions", []), "Ready")
    }
    require(set(NODES) <= ready, f"Nodes missing or not Ready: {sorted(set(NODES) - ready)}")
    print("OK: five expected nodes are Ready")

    config = kubectl("-n", "kube-system", "get", "configmap", "cilium-config")
    require(config.get("data", {}).get("kube-proxy-replacement") == "true",
            "Cilium ConfigMap does not enable kube-proxy replacement")
    pods = kubectl("-n", "kube-system", "get", "pods", "-l", "k8s-app=cilium")["items"]
    ready_pods = {
        pod["spec"]["nodeName"]: pod["metadata"]["name"]
        for pod in pods
        if pod.get("spec", {}).get("nodeName") in NODES
        and pod.get("status", {}).get("phase") == "Running"
        and has_condition(pod.get("status", {}).get("conditions", []), "Ready")
        and not pod["metadata"].get("deletionTimestamp")
    }
    require(set(NODES) <= set(ready_pods),
            f"Nodes without a Ready Cilium pod: {sorted(set(NODES) - set(ready_pods))}")
    for node, pod in sorted(ready_pods.items()):
        status = command("kubectl", "--request-timeout=10s", "-n", "kube-system",
                         "exec", pod, "--", "cilium-dbg", "status")
        require(re.search(r"^KubeProxyReplacement:\s+True\b", status, re.MULTILINE),
                f"Cilium on {node} did not report kube-proxy replacement")
    print("OK: Cilium reports kube-proxy replacement on all five nodes")

    gateway = kubectl("-n", "platform-gateway", "get", "gateway", "shared")
    generation = gateway["metadata"]["generation"]
    status = gateway.get("status", {})
    require(all(has_condition(status.get("conditions", []), kind, generation)
                for kind in ("Accepted", "Programmed")),
            "Gateway is not Accepted and Programmed at its current generation")
    require(any(address.get("value") == GATEWAY_IP for address in status.get("addresses", [])),
            f"Gateway does not report {GATEWAY_IP}")
    listeners = {item["name"]: item for item in status.get("listeners", [])}
    for name in ("http", "https-shores", "tcp", "udp"):
        conditions = listeners.get(name, {}).get("conditions", [])
        require(all(has_condition(conditions, kind, generation)
                    for kind in ("Accepted", "Programmed", "ResolvedRefs")),
                f"Gateway listener {name} is not ready at its current generation")
    print("OK: shared Gateway and four listeners are programmed")

    route = kubectl("-n", "shores-of-ebaria", "get", "httproute", "shores-of-ebaria-website")
    generation = route["metadata"]["generation"]
    parents = route.get("status", {}).get("parents", [])
    for section in ("http", "https-shores"):
        matches = [
            parent for parent in parents
            if parent.get("controllerName") == "io.cilium/gateway-controller"
            and parent.get("parentRef", {}).get("name") == "shared"
            and parent["parentRef"].get("namespace") == "platform-gateway"
            and parent["parentRef"].get("sectionName") == section
        ]
        require(any(all(has_condition(parent.get("conditions", []), kind, generation)
                        for kind in ("Accepted", "ResolvedRefs")) for parent in matches),
                f"Website route is not accepted and resolved on {section}")
    for kind, name in (("issuer", "letsencrypt-production"),
                       ("certificate", "shores-of-ebaria-production")):
        resource = kubectl("-n", "shores-of-ebaria", "get", kind, name)
        require(has_condition(resource.get("status", {}).get("conditions", []), "Ready"),
                f"{kind} {name} is not Ready")
    print("OK: website route and production issuer/certificate are Ready")


def router():
    summary = command("vtysh", "-c", "show bgp ipv4 unicast summary")
    peers = {}
    for line in summary.splitlines():
        fields = line.split()
        if fields and fields[0] in NODES.values():
            require(len(fields) >= 10 and fields[2] == str(NODE_ASN),
                    f"Unexpected BGP summary row: {line}")
            peers[fields[0]] = fields[9]
    missing = set(NODES.values()) - set(peers)
    require(not missing, f"Missing IPv4 BGP peers: {sorted(missing)}")
    down = {peer: state for peer, state in peers.items() if not state.isdecimal()}
    require(not down, f"IPv4 BGP peers not established: {down}")
    print("OK: all five IPv4 BGP peers are established")

    routes = command("ip", "-4", "route", "show", "proto", "bgp")
    match = re.search(rf"^{re.escape(GATEWAY_IP)}(?:/32)?(?:\s[^\n]*)?"
                      r"(?:\n[ \t]+[^\n]*)*", routes, re.MULTILINE)
    require(match is not None, f"No BGP route for {GATEWAY_IP}")
    hops = set(re.findall(r"\bvia\s+(\d+\.\d+\.\d+\.\d+)", match.group(0)))
    missing = set(NODES.values()) - hops
    require(not missing, f"Gateway BGP route missing next hops: {sorted(missing)}")
    print("OK: Gateway BGP route has all five expected next hops")


class IPv6HTTPSConnection(http.client.HTTPSConnection):
    def connect(self):
        error = None
        for family, kind, protocol, _, address in socket.getaddrinfo(
            self.host, self.port, socket.AF_INET6, socket.SOCK_STREAM
        ):
            sock = socket.socket(family, kind, protocol)
            try:
                sock.settimeout(self.timeout)
                sock.connect(address)
                self.sock = self._context.wrap_socket(sock, server_hostname=self.host)
                return
            except OSError as exc:
                error = exc
                sock.close()
        raise OSError(f"IPv6 HTTPS connection failed: {error or 'no IPv6 addresses'}")


def external():
    connection = IPv6HTTPSConnection(HOSTNAME, timeout=10)
    try:
        connection.request("GET", "/", headers={"Cache-Control": "no-cache"})
        response = connection.getresponse()
        require(response.status == 200, f"External HTTPS returned HTTP {response.status}")
    except (OSError, http.client.HTTPException) as exc:
        raise SmokeError(f"External IPv6 HTTPS failed: {exc}") from exc
    finally:
        connection.close()
    print("OK: external IPv6 HTTPS returned 200 with certificate verification")


def main():
    parser = argparse.ArgumentParser(description="Read-only platform smoke checks.")
    parser.add_argument("mode", choices=("cluster", "router", "external"))
    args = parser.parse_args()
    try:
        {"cluster": cluster, "router": router, "external": external}[args.mode]()
    except SmokeError as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1
    except (KeyError, TypeError) as exc:
        print(f"FAIL: unexpected command response: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
