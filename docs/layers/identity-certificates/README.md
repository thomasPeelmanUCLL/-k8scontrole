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

The optional Gateway demo configures a test-only ServiceAccount for route
authorization checks. On 2026-12-26 a temporary, Secret-bound ServiceAccount
token authenticated successfully on control-1 and passed selected
authorization and admission checks. The Secret was deleted after the test.
This does not verify credential delivery or login for a real team. See the
[Gateway layer](../application-edge/README.md).
The tenant hostname suffix policy does not configure DNS, prove domain
ownership, issue HTTPS certificates, or replace namespace RBAC.

The Shores of Ebaria `gateway-route-author` ServiceAccount has namespace-local
HTTPRoute permissions only. On 2026-12-26 selected impersonated authorization
and admission dry runs passed. A temporary Secret-bound token subsequently
authenticated on control-1 and passed selected authorization and admission
checks; the Secret and local token files were removed. Team credential delivery
and remote access remain unverified. Automatic token mounting is disabled but
does not prevent explicit token requests or projected tokens.

The NixOS certificate manager and the Kubernetes `cert-manager` project are
different components. Do not put private keys or plaintext credentials in Git.
On 2026-12-17, Flux reported Kubernetes cert-manager `v1.21.3` installed with
Gateway API support. Its published supported and tested Kubernetes versions
end at 1.36, while this cluster runs 1.37.2; the operator accepted this
compatibility risk.

## Intended change

The operator selected Let's Encrypt with Cloudflare DNS-01 for the Shores
hostname. A staging Issuer and Certificate are prepared behind a suspended
Flux Kustomization, which was observed suspended on 2026-12-26; the Issuer
and Certificate are not deployed or verified. The staging
certificate is not publicly trusted. The Cloudflare token must be provisioned
out of band in `platform-gateway`, not committed to Git. Limit it to the
necessary DNS zone; DNS edit access can affect other records in that zone.
Verify DNS control, staging issuance and renewal behavior before configuring
production issuance and a Gateway HTTPS listener. The public IPv6 HTTPS path
also remains unverified.

If the planned network migration changes control-plane or issuer addresses,
review certificate SANs and issuance paths before switching. OPNsense public
port forwarding alone does not configure or renew application certificates.

See [control-plane PKI](../../../modules/kubernetes/control-plane-pki-only.nix),
[worker certificate fix](../../../modules/kubernetes/easy-certs-fix.nix) and the
[readiness worklist](../../../PRODUCTION_READINESS.md).
