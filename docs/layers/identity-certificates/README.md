# Identity and certificates

## What this layer does

Kubernetes uses credentials and certificates to authenticate components and
protect API traffic. Website HTTPS certificates serve a different purpose:
they authenticate application hostnames to clients.

## Current setup

- Control-plane PKI uses the existing Kubernetes CA and the control-1 CFSSL
  issuer, with explicit NixOS certmgr specifications.
- Workers still use NixOS `easyCerts` and its identity-SAN correction.
- Control-2 and control-3 use the shared service-account signing key and
  pinned public trust material. Live renewal remains unverified.
- Nginx Proxy Manager is the existing external HTTP/HTTPS edge. Its
  certificate management is outside this repository.

The NixOS certificate manager and the Kubernetes `cert-manager` project are
different components. Do not put private keys or plaintext credentials in Git.

## Intended change

Deploy Kubernetes cert-manager for Gateway HTTPS certificates and verify
automatic issuance and renewal. The issuer, DNS ownership and challenge
method are not selected yet.

If the planned network migration changes control-plane or issuer addresses,
review certificate SANs and issuance paths before switching. OPNsense public
port forwarding alone does not configure or renew application certificates.

See [control-plane PKI](../../../modules/control-plane-pki-only.nix),
[worker certificate fix](../../../modules/easy-certs-fix.nix) and the
[readiness worklist](../../../PRODUCTION_READINESS.md).
