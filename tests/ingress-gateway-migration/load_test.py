import argparse
import csv
import hashlib
import http.client
import math
import socket
import sys
import time
from datetime import datetime, timezone
from pathlib import Path


HOST = "demo.shores-of-ebaria.tenants.iswleuven.be"


class IPv6Connection(http.client.HTTPConnection):
    def connect(self):
        addresses = socket.getaddrinfo(
            self.host, self.port, socket.AF_INET6, socket.SOCK_STREAM
        )
        errors = []
        for family, kind, protocol, _, address in addresses:
            sock = socket.socket(family, kind, protocol)
            try:
                sock.settimeout(self.timeout)
                sock.connect(address)
            except OSError as error:
                errors.append(error)
                sock.close()
                continue
            self.sock = sock
            return
        if errors:
            raise errors[-1]
        raise OSError("No IPv6 addresses found")


def positive_seconds(value):
    result = float(value)
    if not math.isfinite(result) or result <= 0:
        raise argparse.ArgumentTypeError("must be a positive finite number")
    return result


def main():
    parser = argparse.ArgumentParser(
        description="Record IPv6 HTTP requests for migration or availability tests."
    )
    parser.add_argument("--duration", type=positive_seconds, default=300)
    parser.add_argument("--interval", type=positive_seconds, default=0.2)
    parser.add_argument("--timeout", type=positive_seconds, default=5)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument(
        "--availability", action="store_true",
        help="Monitor a stable route without requiring a migration transition.",
    )
    args = parser.parse_args()

    start = time.monotonic()
    counts = {"ingress": 0, "gateway": 0}
    failures = 0
    transitions = 0
    last_path = None
    expected_body = None
    interrupted = False
    with args.output.open("x", encoding="utf-8", newline="") as output:
        writer = csv.writer(output)
        writer.writerow(
            ["timestamp_utc", "elapsed_ms", "status", "migration_path", "body_sha256", "error"]
        )
        try:
            while time.monotonic() - start < args.duration:
                timestamp = datetime.now(timezone.utc).isoformat()
                request_start = time.monotonic()
                status = ""
                path = ""
                body_sha256 = ""
                error = ""
                connection = IPv6Connection(HOST, port=80, timeout=args.timeout)
                try:
                    connection.request("GET", "/", headers={"Cache-Control": "no-cache"})
                    response = connection.getresponse()
                    status = response.status
                    path = response.getheader("X-Migration-Path", "")
                    body = response.read()
                    body_sha256 = hashlib.sha256(body).hexdigest()
                    if status != 200 or path not in counts:
                        error = "Unexpected status or migration path"
                    elif not body:
                        error = "Empty response body"
                    elif expected_body is None and path != "ingress" and not args.availability:
                        error = "No successful Ingress baseline"
                    elif expected_body is not None and body != expected_body:
                        error = "Response body differs from baseline"
                    else:
                        if expected_body is None:
                            expected_body = body
                        if last_path is not None and path != last_path:
                            transitions += 1
                        last_path = path
                        counts[path] += 1
                except (OSError, http.client.HTTPException) as exc:
                    error = f"{type(exc).__name__}: {exc}"
                finally:
                    connection.close()
                elapsed_ms = round((time.monotonic() - request_start) * 1000, 3)
                if error:
                    failures += 1
                writer.writerow([timestamp, elapsed_ms, status, path, body_sha256, error])
                output.flush()
                remaining = args.duration - (time.monotonic() - start)
                if remaining > 0:
                    time.sleep(min(args.interval, remaining))
        except KeyboardInterrupt:
            interrupted = True
            print("Stopped by operator.", file=sys.stderr)

    print(
        f"ingress={counts['ingress']} gateway={counts['gateway']} "
        f"failures={failures} transitions={transitions} last_path={last_path}",
        file=sys.stderr,
    )
    success = not interrupted and not failures and last_path is not None
    if not args.availability:
        success = success and all(counts.values()) and last_path == "gateway"
    return 0 if success else 1


if __name__ == "__main__":
    sys.exit(main())
