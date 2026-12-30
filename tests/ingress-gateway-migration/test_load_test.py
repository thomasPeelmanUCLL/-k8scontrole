import contextlib
import csv
import io
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import load_test


class Response:
    def __init__(self, path, body=b"website", status=200):
        self.path = path
        self.body = body
        self.status = status

    def getheader(self, name, default):
        return self.path if name == "X-Migration-Path" else default

    def read(self):
        return self.body


class Connection:
    responses = []

    def __init__(self, host, port, timeout):
        if host != load_test.HOST or port != 18081 or timeout <= 0:
            raise AssertionError("Unexpected connection parameters")

    def request(self, method, path, headers):
        if method != "GET" or path != "/" or headers != {"Cache-Control": "no-cache"}:
            raise AssertionError("Unexpected request")

    def getresponse(self):
        if len(self.responses) > 1:
            response = self.responses.pop(0)
        else:
            response = self.responses[0]
        if isinstance(response, OSError):
            raise response
        return response

    def close(self):
        pass


class LoadTestTests(unittest.TestCase):
    def run_monitor(self, responses):
        Connection.responses = list(responses)
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "results.csv"
            ticks = iter(index / 100 for index in range(1000))
            args = [
                "load_test.py", "--output", str(output),
                "--duration", "0.3", "--interval", "0.01",
            ]
            with (
                patch.object(sys, "argv", args),
                patch.object(load_test, "IPv6Connection", Connection),
                patch.object(load_test.time, "monotonic", side_effect=lambda: next(ticks)),
                patch.object(load_test.time, "sleep"),
                contextlib.redirect_stderr(io.StringIO()),
            ):
                result = load_test.main()
            with output.open(encoding="utf-8", newline="") as stream:
                rows = list(csv.DictReader(stream))
        return result, rows

    def test_records_successful_switch(self):
        result, rows = self.run_monitor([Response("ingress"), Response("gateway")])
        self.assertEqual(result, 0)
        self.assertEqual(rows[0]["migration_path"], "ingress")
        self.assertIn("gateway", [row["migration_path"] for row in rows])
        self.assertTrue(all(not row["error"] for row in rows))

    def test_rejects_changed_content_and_failed_status(self):
        result, rows = self.run_monitor([
            Response("ingress"), Response("gateway", b"wrong"), Response("gateway", status=503)
        ])
        self.assertEqual(result, 1)
        self.assertTrue(any("differs" in row["error"] for row in rows))
        self.assertTrue(any("Unexpected status" in row["error"] for row in rows))

    def test_allows_interleaving_during_rollout_if_gateway_finishes(self):
        result, _ = self.run_monitor([
            Response("ingress"), Response("gateway"), Response("ingress"), Response("gateway")
        ])
        self.assertEqual(result, 0)

    def test_rejects_run_ending_on_ingress(self):
        result, _ = self.run_monitor([
            Response("ingress"), Response("gateway"), Response("ingress")
        ])
        self.assertEqual(result, 1)

    def test_records_connection_failure(self):
        result, rows = self.run_monitor([
            Response("ingress"), OSError("connection failed"), Response("gateway")
        ])
        self.assertEqual(result, 1)
        self.assertTrue(any("connection failed" in row["error"] for row in rows))


if __name__ == "__main__":
    unittest.main()
