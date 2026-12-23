# Operations and evidence

## What this layer does

Monitoring, tests, recovery procedures and measurements show whether the
platform actually works. A configuration that builds is not by itself proof
that routes, applications or failover work.

## Current setup

FRR and HAProxy were verified active after the router stage was switched. The
API was ready through HAProxy. All five nodes, including the newly registered
control-2 and control-3, were Ready at the latest node check.
All ten BGP sessions are established, with no BGP routes shown. Prometheus and
Grafana are not deployed; certificate renewal, restore and broader failure
behavior remain unverified.

The Gateway demo's flake check tests rendered RBAC and a mock authorization
checker. The optional live checker and its impersonation requirements are
documented in the [Gateway layer](../application-edge/README.md); neither
check proves that traffic flows.

## Required evidence

- Verify routes on FRR and service access from outside Kubernetes.
- For the planned OPNsense network, test management access, WAN/LAN routing,
  NAT, firewall rules, return traffic and rollback before migrating workloads.
- Run a continuous load test during Ingress-to-Gateway migration.
- Power off a node receiving traffic; measure route withdrawal and failed
  requests, tune the configuration, and measure again.
- Keep reproducible scripts and record decisions, results, issues and AI use.

See [target architecture](../../TARGET_ARCHITECTURE.md) and the
[readiness worklist](../../../PRODUCTION_READINESS.md).
