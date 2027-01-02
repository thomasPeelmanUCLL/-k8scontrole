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

The operator initially selected Let's Encrypt with Cloudflare DNS-01 for the
Shores hostname, then selected HTTP-01 instead. The repository prepares an
HTTP-01 staging Issuer and Certificate in `shores-of-ebaria` behind a Flux
Kustomization. On 2026-12-26 the staging manifests passed a server-side dry
run while the Kustomization remained suspended; neither resource was created.
On 2026-12-30 Flux applied revision `ce9bcdf`; the staging Issuer,
Certificate and CertificateRequest reported Ready, and the ACME Order was
valid. Certificate renewal has not been tested.
The repository separately enables a production Issuer and Certificate for
the same hostname, with distinct account and TLS Secrets. On 2026-12-30
Flux applied revision `be7cf65`; the production Certificate and
CertificateRequest were Ready and the ACME Order was valid. Its certificate
had the expected DNS name and a Let's Encrypt production issuer. Renewal has
not been tested.
The repository prepares a ReferenceGrant in `shores-of-ebaria` allowing
Gateways in `platform-gateway` to reference only the production TLS Secret.
It is not restricted to an individual Gateway within that namespace; its
live reconciliation was observed at revision `241f95c`. The repository also
prepares a hostname- and namespace-restricted HTTPS Gateway listener and
attaches the Shores route. On 2026-12-30 Flux applied revision `a8b0c82`;
the listener reported Accepted, ResolvedRefs and Programmed, and the route
reported Accepted and ResolvedRefs for HTTPS. From the FRR VM, an HTTPS
request to the Gateway IP returned 200 with a verified Let's Encrypt
certificate for the hostname. The FRR VM does not yet expose HTTPS.
The solver's
temporary HTTPRoute is intended to attach through the existing namespace
selector and hostname policy, without changing either. The staging
certificate and its Secret would be in the Shores namespace and are not
configured for Gateway HTTPS. A staging certificate is not publicly trusted.
Do not provision a Cloudflare token for the superseded DNS-01 plan.
On 2026-12-26, a query to the public resolver 1.1.1.1 returned Cloudflare
nameservers for `iswleuven.be` and NXDOMAIN for `tenants.iswleuven.be`, the
Shores hostname and its ACME challenge name. This does not verify account
access or a public traffic path. HTTP-01 needs public DNS and a working port 80
path to the challenge solver. The existing Gateway listener namespace selector
and hostname policy must also allow the solver's temporary HTTPRoute without
weakening tenant isolation. On 2026-12-26 selected impersonated checks allowed
cert-manager to create and delete solver resources in the Shores namespace,
and a solver-like HTTPRoute passed a server-side admission dry run. This does
not verify actual solver operation. The operator selected an IPv6 HTTP path
through the existing load-balancer VM instead of the earlier single-node test.
Verify staging issuance and renewal before configuring production issuance and
a Gateway HTTPS listener. Public IPv6 HTTPS remains unverified.

The former `bgp-gateway-ipv6-http-test-k8s-lb-1` target prepared an IPv6
port 80 listener on the FRR VM, forwarding to the IPv4 Gateway address while
retaining the active API, BGP and IPv4 HTTP test configuration. This listener
permits access to eligible shared HTTP routes. On 2026-12-30 its build and
configuration check passed. During a temporary activation, an external Windows
client received HTTP 200 for the Shores hostname over IPv6; the client
overrode DNS to target the VM, so this did not verify public DNS or HTTPS.
The previous system was restored, the IPv6 listener and its firewall rule
were absent, and the existing IPv4 HTTP path and five BGP next hops passed
checks. Do not activate the older IPv6 stage as a replacement for the current
Gateway routing configuration. The operator then chose persistent IPv6 HTTP.
After a guarded persistent switch, both system pointers matched the new
configuration, HAProxy and FRR were active, all five BGP next hops remained,
and an external DNS-overridden IPv6 HTTP request returned 200. The rollback
timer was stopped. The operator then added an AAAA record for the VM; both
1.1.1.1 and 8.8.8.8 returned it, and an external IPv6 HTTP request using DNS
returned 200. The staging certificate is not publicly trusted or configured
for Gateway HTTPS.

The former `bgp-gateway-ipv6-https-test-k8s-lb-1` target was configured to
preserve that HTTP setup and proxy IPv6 port 443 as TCP to the Gateway IP;
TLS terminates at the Gateway, not on the VM. It opens the VM's IPv6 firewall
for port 443 and may expose any eligible Gateway HTTPS listener. The target
and public HTTPS path have not yet been activated or verified.

If the planned network migration changes control-plane or issuer addresses,
review certificate SANs and issuance paths before switching. OPNsense public
port forwarding alone does not configure or renew application certificates.

See [control-plane PKI](../../../modules/kubernetes/control-plane-pki-only.nix),
[worker certificate fix](../../../modules/kubernetes/easy-certs-fix.nix) and the
[readiness worklist](../../../PRODUCTION_READINESS.md).
