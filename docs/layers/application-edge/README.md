# Application edge and Gateway

## What this layer does

The application edge receives client traffic and chooses an application
backend. DNS maps names to entry points; an ingress or Gateway handles the
appropriate protocol and routes traffic to Kubernetes Services.

## Current setup

The documented current path is:

```text
Client -> CloudStack public entry -> Nginx Proxy Manager
       -> ingress-ngINX NodePort -> Kubernetes Service -> application
```

Nginx Proxy Manager is outside this repository. Ingress NGINX uses NodePorts
`31644` for HTTP and `31079` for HTTPS. On 2027-01-01 Flux applied the
Headlamp server and Ingress removal; both were absent afterward. The external
NPM proxy and DNS were not checked or removed as part of this change.

On 2026-12-26, the Shores of Ebaria Ingress was excluded from its app Flux
inventory with pruning disabled. The infrastructure Kustomization adopted the
same Ingress with unchanged routing and prune protection. Three requests
returned HTTP 200 through control-1's IPv4 NodePort.

The Shores of Ebaria team identity has HTTPRoute permissions only. On
2026-12-26 selected impersonated authorization and admission dry runs passed.
A temporary Secret-bound token then authenticated on control-1, passed
selected permission and admission checks, and was cleaned up. Credential
delivery and remote access remain unverified.
Before enabling Gateway access, a read-only check found no HTTPRoutes,
GRPCRoutes or ReferenceGrants in the namespace. Existing routes are not
retroactively checked by hostname admission. On 2026-12-26 infrastructure
reconciled the Gateway access label onto the same protected Namespace. The
same protected Ingress retained its checked routing fields, and three
requests returned HTTP 200. No Shores routes or ReferenceGrants were listed
afterward. A temporary HTTPRoute created while impersonating the route author
then reported Accepted and ResolvedRefs at its current generation and returned
HTTP 200 through control-1's IPv4 Gateway NodePort. After deletion, the same
hostname returned HTTP 404 and the existing Ingress returned HTTP 200.
The test does not verify DNS, TLS, LoadBalancer access or credential delivery.
An HTTPRoute for `shores-of-ebaria.tenants.iswleuven.be` is in this repository
alongside the existing Ingress. Its separate Flux reconciler was deployed
suspended, passed selected identity checks and was switched to this
repository's separate route subdirectory. On 2026-12-26 the enabled reconciler
became Ready and owned only this HTTPRoute. The route reported Accepted and
ResolvedRefs at its current generation, and three HTTP requests through the
Gateway NodePort returned 200; three requests to the existing Ingress also
returned 200. This does not verify public DNS, HTTPS or external reachability.
The route targets only the HTTP listener. The repository prepares an HTTP-01
staging Issuer and Certificate in the Shores namespace behind a suspended Flux
Kustomization. This configuration has not been deployed and does not configure
a public HTTPS listener.

On 2026-12-26, the load-balancer VM's HAProxy was active, ports 80 and 443
had no listening sockets, and its IPv6 firewall did not allow port 80. From
that VM, the Shores hostname returned HTTP 200 through the Gateway's IPv4
NodePort `32284` on each of the five nodes. This does not verify public IPv6
reachability or the CloudStack firewall.

The former `gateway-http-stage-k8s-lb-1` NixOS target prepared an IPv6 port 80
HAProxy frontend to those five NodePorts while preserving the API frontend
and staged FRR configuration. It did not open the firewall and was not
persistently deployed. On 2026-12-26 it was activated temporarily with a
rollback watchdog; the firewall was unchanged, but an immediate local
connection to port 80 failed. The baseline was restored and HAProxy was
active. During the test one load-balanced API readiness sample reported an
etcd failure; the cause and any relationship to the test remain unknown.
HAProxy's journal subsequently showed the new worker loaded successfully
after the reload and the `gateway_http` proxy stopped during rollback. The
immediate failure may have been a reload-readiness race; this is unverified.
On 2026-12-27 a second temporary activation returned HTTP 200 on its first
probe and five subsequent samples through the load-balancer's local IPv6
address. The firewall was unchanged and the baseline was restored. A concurrent
load-balanced API monitor passed 90 samples; external reachability remains
unverified.
In a subsequent temporary public port 80 test, an external WSL client reported
`Network is unreachable` before connecting. The operator reported that the
baseline was restored and the temporary firewall rule removed; the concurrent
load-balanced API monitor passed 120 samples. This does not establish whether
the load balancer is reachable from an IPv6-capable external client. A second
temporary test timed out twice from a Windows client while an HTTPS request to
Cloudflare succeeded over IPv6. The operator reported the baseline and firewall
rule restored and 120 passing concurrent API samples. The timeout's location
and cause remain unverified; an IPv6 traceroute received no replies.
Its backend checks only TCP connectivity. NodePort
`32284` was observed live but is not pinned in the Gateway Service definition;
verify it before activation and after Service recreation. Public exposure
would make all routes on the shared HTTP listener reachable, not just Shores.

The repository configures Cilium's Gateway controller and a shared `shared`
Gateway in `platform-gateway`. The live HTTP, TCP and UDP listeners last
observed on 2026-12-26 selected namespaces labeled
`platform.example.org/gateway-access=allowed`; the TCP and UDP listeners also
select the `gateway-demo-backend` namespace by name.
Only platform administrators should be able to apply that label; namespace
RBAC must enforce this. On 2026-12-17, the Gateway and its three listeners
were accepted but not programmed while awaiting an address. The Gateway later
received `198.18.0.1` from the configured pool. TCP and UDP ports `8080` and
`5353` are initial test ports, not a final allocation. The existing ingress
path is unchanged.

The [Gateway demo](../../../tests/gateway-demo/) is prepared for persistent
Flux reconciliation, but the new Kustomization has not yet been deployed or
verified live. It includes HTTP, TCP and UDP routes and a ReferenceGrant in the
backend namespace. The grant permits only HTTPRoutes from `gateway-demo` to
reference its `web` Service; a cross-namespace backend reference is otherwise
not permitted. Route attachment to the Gateway is authorized separately by
the Gateway's namespace selector. Once deployed, it exposes test endpoints
wherever the Gateway is reachable.
The demo requires dual-stack Services and configures nginx to listen on IPv4
and IPv6. On 2026-12-26, the operator applied this configuration, the web
Deployment rolled out, and both Services showed IPv4 and IPv6 EndpointSlices.

On 2026-12-29, from the FRR VM, an HTTP request to TCP port `8080` on the
Gateway IP returned 200 with an nginx response. A DNS query to UDP port `5353`
on the same IP returned `NOERROR`, with zero answers and two additional
records. These tests did not uniquely establish backend identity or verify
external TCP or UDP access at that time.
An external Windows client also received an nginx HTTP 200 response through
the public test port using the demo HTTP hostname. The live demo HTTPRoute
then referenced `gateway-demo-backend/web`, reported Accepted and ResolvedRefs
at its current generation, and the ReferenceGrant permitted that reference.
The response did not uniquely establish the backend identity.

On 2027-01-01, the operator deleted the `gateway-demo` and
`gateway-demo-backend` namespaces after inventorying their resources. Both
namespaces were subsequently absent and the shared Gateway remained
Programmed. The demo HTTP, TCP, UDP and cross-namespace ReferenceGrant
resources must be recreated before repeating those demonstrations.

Before deploying the demo through Flux, inventory both demo namespaces and
any existing resources to avoid unintentionally adopting them. Verify the
shared Gateway, its listeners, namespace selector and approved traffic paths.
Publishing this configuration to the Flux branch will create the demo after
`platform-gateway` is ready. The dedicated `gateway-demo` Kustomization uses
`prune: false`: removing resources from Git or removing the Kustomization
does not clean up the demo or its namespaces. Stop reconciliation and
explicitly review and remove resources when cleanup is intended; otherwise
Flux will recreate deleted resources.

After deployment, verify on control-1:

```bash
sudo kubectl -n flux-system get kustomization gateway-demo
sudo kubectl -n gateway-demo-backend rollout status deployment/web --timeout=120s
sudo kubectl -n gateway-demo-backend rollout status deployment/dns --timeout=120s
sudo kubectl get httproutes,tcproutes,udproutes,referencegrants -A
```

Inspect the route parent conditions for the current generation, the backend
EndpointSlices, and the ReferenceGrant before testing. The grant permits the
HTTPRoute in `gateway-demo` to reference the `web` Service in
`gateway-demo-backend`; Gateway listener selection is a separate permission.
Test HTTP, TCP and UDP from the router and an approved external client.
External TCP/UDP forwarding was temporary and must not be assumed active;
any new forwarding or firewall changes need separate approval. The demo
reconciler does not manage the shared Gateway, production routes or
certificates.

The former `bgp-gateway-protocol-test-k8s-lb-1` target prepared temporary
IPv4 test proxies on the FRR VM: TCP `8080` to Gateway TCP `8080`, and UDP
`15353` to Gateway UDP `5353`. UDP `5353` on the VM was already occupied by
systemd-resolved. The target retained the API and existing HTTP test listener
and was not a production UDP proxy. On 2026-12-29 its Nix build and
configuration check passed. A guarded temporary activation passed local TCP
and UDP checks. After the operator reported adding CloudStack forwarding
rules, a Windows client received an nginx HTTP 200 response on public TCP
`8080` and a DNS `NOERROR` response on public UDP `15353`. The response
content did not independently establish backend identity. The CloudStack
rules were not independently inspected. The previous system was restored;
the test service and listeners were absent, the test firewall rules were
absent, the existing HTTP listener returned 200, and all five BGP next hops
remained. The operator reported removing the temporary CloudStack rules;
their removal was not independently inspected.

The optional Nix proxies for the NodePort HTTP test, the TCP/UDP test and
the older migration demo have been removed. This does not remove Gateway
routes. A future external TCP/UDP test requires a new entry path and
separately approved network changes.

The demo also configures a test ServiceAccount, `gateway-route-author`, with a
Role to manage HTTPRoutes, TCPRoutes and UDPRoutes only in `gateway-demo`.
It does not grant management of Namespaces, the shared Gateway, or the backend
ReferenceGrant. This identity is for testing, not a real team's credentials.
On 2026-12-23, the operator applied the demo and the
impersonated authorization checks passed for the configured route permissions
and selected denials. The existing HTTPRoute reported `Accepted=True` and
`ResolvedRefs=True`, both observed at its current generation. The operator
also impersonated the identity to create a temporary HTTPRoute; it reached
`Accepted=True` and `ResolvedRefs=True` at generation 1 and was then deleted.
Traffic through that temporary route was not tested.

On 2026-12-26, further impersonated checks allowed HTTPRoute creation in
`gateway-demo` and denied it in `gateway-demo-backend`. Selected checks also
denied namespace and Gateway patches, role-binding creation, ServiceAccount
token creation, impersonation, and admission-policy patches. Server-side dry
runs as this identity allowed its own hostname, denied another tenant's
hostname through the admission policy, and denied a namespace-label patch.
These impersonated checks do not verify credentials or all possible
privileges. The demo role still grants TCPRoute and UDPRoute management; the
shared TCP and UDP listeners have separate namespace restrictions.

Later on 2026-12-26, a temporary Secret-bound token for the same ServiceAccount
authenticated on control-1 without impersonation. Selected permission checks
allowed HTTPRoute creation in `gateway-demo` and denied creation in the
backend namespace, namespace and Gateway patches, and RoleBinding creation.
Server-side dry runs allowed the team's own hostname, denied another tenant's
hostname through admission, and denied a route in the backend namespace. The
token-bound Secret was deleted and the local token files were removed. This
does not verify a real team's credential delivery, remote access, or all
possible privileges.

On 2026-12-23, a separate temporary namespace test initially rejected an
unlabeled HTTPRoute with `NotAllowedByListeners` and accepted it after the
allow label was added. After the label was removed, the route still reported
`Accepted=True` for at least 90 seconds. The namespace was then deleted.
A second temporary test confirmed that its unique backend continued returning
HTTP 200 through the Gateway NodePort for 90 seconds after label removal;
an existing demo route also returned HTTP 200 as a control. The route remained
`Accepted=True`, and the test namespace was deleted afterward. The cause and
whether revocation eventually occurs are unverified. Do not rely on label
removal as immediate revocation or onboard production tenants on that basis.

In a third temporary test on the same day, the route remained accepted and
served its unique backend for 30 seconds after label removal. Annotating only
the temporary HTTPRoute was followed by `Accepted=False` with
`NotAllowedByListeners`; its backend still returned HTTP 200 in the first
sample and the Gateway returned HTTP 404 in the next sample, 10 seconds later.
The existing demo route returned HTTP 200 throughout, and the temporary
namespace was deleted. This supports a missed-reconciliation explanation,
but does not prove the internal cause or establish annotation as a reliable
revocation procedure.

After upgrading to Cilium `1.21.0-pre.5`, another temporary HTTPRoute test
removed the allow label without annotating the route. The first sample showed
`Accepted=False:NotAllowedByListeners` while the test backend still returned
HTTP 200. By the 10-second sample the Gateway returned HTTP 404, and it
continued to do so through 90 seconds; the existing demo route returned
HTTP 200 throughout. The test namespace was deleted. This verifies the
observed IPv4 HTTP NodePort path only, not immediate revocation, TCP or UDP
routes, other paths, or production tenant isolation.

After the upgrade, the demo TCPRoute and UDPRoute reported `Accepted=True`
and `ResolvedRefs=True`. An HTTP request to the TCP NodePort at control-1's
IPv4 address returned 200, and a DNS query to its UDP NodePort returned
`NOERROR`; these checks did not independently verify the backend identity.
From the Windows environment, the demo HTTP route returned 200 through
control-1's IPv6 NodePort. Requests to its TCP NodePort and a DNS query to
its UDP NodePort timed out from that environment; the operator reported
opening ports, but both tests timed out again. The causes were not established.
The reported CloudStack IPv6 rules targeted worker-2, while the initial
external probes targeted control-1. Retesting worker-2 externally returned
HTTP 200 on the HTTP NodePort, but the TCP and UDP probes timed out. An
internal IPv6 test from control-1 to worker-2 also returned HTTP 200 on the
HTTP NodePort, while the TCP connection failed and the UDP query reported
host unreachable. This does not by itself identify the blocking layer.
None of these checks uses a Gateway LoadBalancer address.

On 2026-12-26 the Gateway Service reported dual-stack addresses. Worker-2's
Cilium service list showed IPv6 TCP and UDP NodePorts without backends,
while the corresponding IPv4 NodePorts had backends. The demo `web` and
`dns` Services each had only IPv4 EndpointSlices, although their pods had
both IPv4 and IPv6 addresses. This is consistent with the missing IPv6
backends in the observed service entries; IPv6 backend listening and
end-to-end traffic remained to be checked. A subsequent direct query from
control-1 to the DNS pod returned `NOERROR` over both IPv4 and IPv6. The web
pod's nginx configuration listened on IPv4 port 8080, and a direct IPv6
connection failed.
An isolated temporary Gateway and dual-stack DNS Service then returned
`NOERROR` via IPv4 and IPv6 UDP NodePorts from control-1. Both
EndpointSlice families were present and the UDPRoute reported Accepted and
ResolvedRefs. The namespace was submitted for deletion; external access was
not tested. A separate temporary TCP Gateway and dual-stack nginx Service,
with nginx listening on both IP families, returned the expected backend
response over both IPv4 and IPv6 NodePorts from control-1. Its TCPRoute
reported Accepted and ResolvedRefs, and its namespace was submitted for
deletion.

After applying the dual-stack demo, an external Windows client reached the
shared Gateway on worker-2 over IPv6: HTTP through the TCP NodePort returned
200, and a DNS query through the UDP NodePort returned `NOERROR`. The existing
HTTP route also returned 200. Windows `nslookup` timed out for the UDP test,
but a separate UDP DNS query from Python received a valid response; its
timeout remains unexplained. This tests those NodePorts, not a Gateway
LoadBalancer address or general external reachability.

A temporary HTTPS Gateway with a self-signed certificate returned HTTP 200
from its unique backend through control-1's IPv4 NodePort. The client verified
the certificate using the temporary certificate as its trust anchor, and the
HTTPRoute reported Accepted and ResolvedRefs. The Gateway still reported
`Programmed=False` without an address during this test. The namespace was
submitted for deletion. This does not verify external HTTPS, public
certificate issuance, renewal, or a LoadBalancer path.

In a hostname-ownership test, two separately labeled temporary namespaces
each attached an HTTPRoute for the same unique hostname. Both routes reported
Accepted and ResolvedRefs. Before the second route was created, the first
backend served the hostname. After both attached, six requests returned three
responses from the first backend, two from the second, and one HTTP 503.
The operator requested deletion of both namespaces. This demonstrated that
the setup before the admission policy did not enforce exclusive hostname
ownership for the tested HTTP path; it does not establish a general
traffic-selection rule.

The repository now defines a fail-closed admission policy for new or updated
HTTPRoutes and GRPCRoutes that reference `platform-gateway/shared`. It requires
every hostname to be the route namespace's
`<namespace>.tenants.iswleuven.be` name or a subdomain of it, including
wildcards such as `*.team-a.tenants.iswleuven.be`. Hostnames are required.
Other Gateways are outside this policy. On 2026-12-26 an isolated temporary
policy using the same expression and a binding scoped to a temporary namespace
passed live API admission tests: valid and wildcard HTTPRoutes, a valid
GRPCRoute and an unrelated Gateway were allowed; another tenant's hostname,
mixed hostnames and
missing HTTPRoute hostnames were denied, as was an invalid GRPCRoute hostname.
An invalid HTTPRoute update was denied and a wildcard update was allowed.
The API reported an empty type-checking result. The temporary binding, policy
and namespace were submitted for deletion.

Flux then applied the permanent policy and deny binding at revision `7a49fef`.
The API reported an empty type-checking result. Server-side dry runs denied
HTTPRoute updates with another tenant's hostname or no hostname, allowed an
own-suffix wildcard update, denied a GRPCRoute with another tenant's hostname,
and allowed a GRPCRoute using its own suffix. The demo returned HTTP 200 on
control-1's IPv4 NodePort after deployment. These checks cover selected
admission cases and one traffic path, not production isolation generally.
Admission does not revalidate existing routes; maintain an inventory of them.
Removing the binding disables this admission enforcement but does not restore
any previously changed routes. Flux tracks this directory, so publishing the
binding to its configured branch enables enforcement when Flux reconciles.

The exact hostname `ebaria.tenants.iswleuven.be` remains reserved for
`shores-of-ebaria`, including against a future namespace named `ebaria`; this
does not grant subdomains or wildcards. On 2026-12-30 Flux applied the
reservation at revision `1c7cec6`, and selected live admission dry runs passed.
Flux later reconciled an HTTP-only route for that name, which returned HTTP 200
over IPv6 using a DNS override. Public resolvers returned an AAAA record, while
one client router returned NXDOMAIN; HTTPS was not configured for this name.
The operator subsequently selected `shores-of-ebaria.tenants.iswleuven.be`
as the sole website hostname. Removing the extra route from this repository
does not delete the live route because its Flux Kustomization has pruning
disabled. The live route and extra DNS record require separate removal and
verification. The reservation is retained to prevent another namespace from
claiming the name while its DNS record may still exist.

An opt-in [migration demo](../../../tests/ingress-gateway-migration/) uses
a separate copy of the Shores application, an Ingress and an HTTPRoute for
`demo.shores-of-ebaria.tenants.iswleuven.be`. On 2026-12-30 the operator
manually applied these resources, the Deployment rolled out, the HTTPRoute
reported Accepted and ResolvedRefs, and requests from the load-balancer VM
returned HTTP 200 through all five Ingress NodePorts and the Gateway IP.
These resources are outside Flux. The demo is HTTP only, not HTTPS.

The earlier design used a separate NGINX Deployment and NodePort Service;
the operator manually deployed them and verified the Ingress path through
all five NodePorts. An opt-in load-balancer configuration temporarily exposed
port 18081 with an automatic rollback. Local HTTP and existing HTTPS returned
200, but an external request to port 18081 timed out. The running system and
persistent profile later matched the original configuration, and port 18081
was no longer listening or present in the inspected firewall rules. The
separate NGINX resources remain deployed until explicitly removed.

The current demo uses the existing public IPv6 port 80 and does not
need the separate NGINX proxy. Its initial route points the Gateway to the
ingress-nginx controller Service, and its final route points directly to the
demo Service. The initial route needs a temporary ReferenceGrant in
`ingress-nginx`: it permits HTTPRoutes from the entire `shores-of-ebaria`
namespace to reference that Service, not only the demo route. Review this
additional cross-namespace access before applying it, and remove it only after
the route no longer needs it. On 2026-12-30 the operator applied the grant and
initial route. A public IPv6 request returned HTTP 200 with the ingress marker,
and ingress-nginx logged that request to the demo backend. Public DNS for the
demo then pointed to the load balancer's IPv6 address. The operator switched
the route to the direct Service; its current-generation status reported
Accepted and ResolvedRefs. The grant remains live and is no longer needed by
the direct route. The Gateway already fronts both stages, so report
the experiment as removing Ingress from the backend path, not moving the
public entry point from Ingress to Gateway.

The demo's IPv6 load test records each response, body fingerprint, latency
and selected proxy path in a CSV file. It requires successful Ingress and
Gateway samples, a final Gateway sample and no failures or body changes.
It reports path transitions, which may include interleaving while Gateway
configuration propagates. Run it from an IPv6-capable client with
`python tests/ingress-gateway-migration/load_test.py --duration 300 --output migration-results.csv`.
It makes sequential requests, so delays and timeouts reduce the sampling rate.
The test uses public IPv6 port 80. The Gateway response header indicates the
selected route configuration, not independent proof of the path; verify the
Ingress and direct backends separately. A successful run only describes the
sampled client and interval, not all users or all failure conditions. DNS,
the grant, route status and both public paths must be checked before the
measured switch. Publishing configuration, creating DNS, applying either
route stage and removing demo resources require separate operator approval.

The 600-second public IPv6 run on 2026-12-30 recorded 445 successful ingress
samples, 1,427 successful gateway samples and one HTTP 503. The failed request
started at 22:30:37.044 UTC, lasted 112 ms and carried the gateway marker;
the next sample succeeded. The switch was started at 22:30:36 UTC and applied
at 22:30:37 UTC. Envoy logs on the nodes showed cluster updates and initial
endpoint-discovery timeout warnings around 22:30:37.25-37.30 UTC. Client and
node clocks were not compared, and these logs do not establish the 503's
cause. The run did not demonstrate zero observed failures.

An opt-in [warmup route](../../../tests/ingress-gateway-migration/routes/warmup/)
references the same direct Service on the same Gateway under
`migration-warmup.shores-of-ebaria.tenants.iswleuven.be`.
The hypothesis is that keeping this route in place loads the direct backend
before switching the demo route; neither backend propagation nor zero failures
is guaranteed. It is not in the demo's base Kustomization or Flux. Applying it
modifies the shared Gateway configuration and makes that hostname reachable
through the public HTTP listener to clients supplying its Host header, even
without DNS. It is not access-controlled. Approval is required before
applying it, resetting the demo route, switching again, or deleting resources.

On 2026-12-30 the operator applied the warmup route; it reported Accepted
and ResolvedRefs at generation 1. One public IPv6 request and requests through
all five IPv4 Gateway NodePorts returned HTTP 200 with the warmup marker.
After the demo route was reset to Ingress, a public request returned 200 and
was independently observed in ingress-nginx logs. During the staged repeat,
the direct route was applied at 22:53:10 UTC and reported Accepted and
ResolvedRefs at generation 5. The 600-second public IPv6 run recorded 163
successful ingress samples, 1,721 successful gateway samples, zero failures
and one transition; all 1,884 response bodies had the same fingerprint.
The first request began at 22:52:13 UTC and the last at 23:02:13 UTC.
This is zero observed failures for one sequential client, not proof of
uninterrupted service for all users or that warmup caused the improvement.
The warmup route and namespace-wide grant remained applied after the run.

On 2027-01-01, the operator removed both migration HTTPRoutes, the migration
Ingress, Deployment and Service, the old proxy Deployment, Service and
ConfigMaps, and the `shores-migration-ingress` ReferenceGrant. The remaining
Shores resource inventory contained the production website resources and
default CA ConfigMap. The production route was Accepted and ResolvedRefs at
its current generation after the test routes were removed, and an external
IPv6 HTTPS request returned 200 after cleanup. The operator also removed the
two local migration result CSVs; the summarized measurements above remain,
but the raw files in that workspace are no longer available. Whether other
copies or demo DNS records remain has not been checked.

To recreate the migration demo after cleanup, verify that the
`shores-of-ebaria` namespace, shared Gateway, ingress-nginx, DNS and intended
external access are in place. The demo is separate from the production
website but exposes an HTTP test hostname. With operator approval, from the
repository root on control-1, create the demo application and Ingress:

```bash
sudo kubectl apply -f tests/ingress-gateway-migration/application.yaml \
  -f tests/ingress-gateway-migration/ingress.yaml
sudo kubectl -n shores-of-ebaria rollout status deployment/shores-migration-demo --timeout=120s
```

The base Kustomization also applies the direct Gateway route, so the two
explicit files above are used when preparing the initial Ingress stage.
After separate approval, apply the warmup and `routes/via-ingress`
Kustomizations using the staged procedure below. The latter creates the broad
`ingress-nginx` ReferenceGrant and routes the demo through ingress-nginx.
Check route conditions and independently verify the intended external path
before starting a load test; preserve its raw output. Switch only after
approval. The older `proxy/base` resources were for an alternative test
method and are not required for this procedure. This procedure leaves the
production website, shared Gateway and certificates intact.

For the staged repeat:

1. On control-1, review and server-dry-run
   `kubectl apply --dry-run=server -k tests/ingress-gateway-migration/routes/warmup`.
   After approval, apply that Kustomization and inspect
   `kubectl -n shores-of-ebaria describe httproute shores-migration-warmup`.
   Confirm Accepted and ResolvedRefs are True for its current generation.
2. From Windows on the IPv6-capable connection, test without creating DNS:

   ```powershell
   curl.exe --noproxy "*" -6 --fail --show-error --max-time 15 `
     --resolve "migration-warmup.shores-of-ebaria.tenants.iswleuven.be:80:[2001:6a8:2880:1483:1:ff:fed6:2c]" `
     -D - -o NUL "http://migration-warmup.shores-of-ebaria.tenants.iswleuven.be/"
   ```

   Check for HTTP 200 and `X-Migration-Path: warmup`. A single public request
   does not verify every node. On control-1, retrieve the current Gateway
   HTTP NodePort:

   ```bash
   sudo kubectl -n platform-gateway get service cilium-gateway-shared \
     -o jsonpath='{.spec.ports[?(@.port==80)].nodePort}{"\n"}'
   ```

   On the load-balancer VM, replace `<port>` with that value and probe every
   node. Check every response is HTTP 200 with the warmup marker:

   ```bash
   for node in 10.1.1.237 10.1.1.178 10.1.1.141 10.1.1.71 10.1.1.154; do
     echo "=== $node ==="
     curl --noproxy '*' --fail --show-error --max-time 10 \
       -H 'Host: migration-warmup.shores-of-ebaria.tenants.iswleuven.be' \
       -D - -o /dev/null "http://$node:<port>/"
   done
   ```

   If any check fails, stop. NodePort probes do not prove which Envoy instance
   served each request or that every Envoy has loaded the backend.
3. After separate approval, apply the `routes/via-ingress` Kustomization.
   The namespace-wide ReferenceGrant must still exist. Confirm the demo route
   is Accepted and ResolvedRefs at its current generation, check public HTTP
   returns the ingress marker and independently check ingress-nginx logs.
   Keep the warmup route present.
4. Start the existing load test on the IPv6 client with a new CSV filename.
   Once successful ingress samples are being recorded, after separate
   approval apply `routes/gateway` on control-1 and record UTC start and
   completion times. Confirm route status and finish the test. Preserve both
   the original failed run and the new CSV; do not infer an outage duration
   from the sampling interval or a universal zero-downtime guarantee.
5. Only after explicit cleanup approval, delete the warmup route and the
   no-longer-needed grant separately and verify the direct demo route and
   public response again. Removing files from Git does not delete these
   manually applied resources.

On 2026-12-26 the live inventory showed one HTTPRoute, `gateway-demo/web`,
using `gateway-demo.invalid`, and no GRPCRoutes. The demo manifest now uses
`gateway-demo.tenants.iswleuven.be`. The operator temporarily added that
hostname to the live route alongside `gateway-demo.invalid`; requests with
both Host headers returned HTTP 200 through control-1's IPv4 NodePort. After
the operator removed the old hostname, that path returned HTTP 404 for the old
name and HTTP 200 for the new name. No DNS record or certificate for the new
name is established by this change.

The [Gateway API cross-namespace guide](https://gateway-api.sigs.k8s.io/guides/user-guides/multiple-ns/)
describes the same selector pattern and says only matching namespaces may
attach. The [Cilium 1.20 Gateway documentation](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/)
describes the operator validating routes and supplying Envoy configuration;
the failed revocation is not explained by the documented selector semantics.
Cilium's [1.20 compatibility matrix](https://docs.cilium.io/en/v1.20/network/kubernetes/compatibility/)
lists Kubernetes 1.33-1.36 for end-to-end testing, while this cluster has been
reported as 1.37.2. That version difference is a risk, not an established cause.

The [Cilium 1.20.5 namespace watch handler](https://github.com/cilium/cilium/blob/v1.20.5/operator/pkg/gateway-api/watch-handlers/namespaces.go)
identifies affected Gateways by listing namespaces that currently match the
selector. After label removal, the namespace may no longer be in that list, so
the Gateway may not be queued for reconciliation. This matches the observed
behavior, but the running controller's internal execution has not been traced.
On 2026-12-23, the operator Deployment specified image `v1.20.5`, and both
operator pods reported the corresponding image digest. The queried
HelmRelease `lastAppliedRevision` field was empty.
[Upstream PR 49238](https://github.com/cilium/cilium/pull/49238) changes the
handler to match the event object's labels; the
[1.20.6 handler](https://github.com/cilium/cilium/blob/v1.20.6/operator/pkg/gateway-api/watch-handlers/namespaces.go)
still uses the old approach. The pre-release test above supports the change
working for the tested path, but does not establish a safe production upgrade.

The existing TCP and UDP demo routes remain in `gateway-demo-backend` and
are not writable by this identity under the demo Role. A new TCP or UDP
route in `gateway-demo` cannot attach to the existing shared TCP or UDP
listeners because they are assigned to `gateway-demo-backend`. A route also
needs an appropriate Service or separately authorized cross-namespace
backend; the existing ReferenceGrant permits only the demo HTTPRoute to use
`web` across namespaces.

The repository now additionally selects `gateway-demo-backend` as the sole
namespace for the existing TCP port 8080 and UDP port 5353 listeners, using
Kubernetes' immutable `kubernetes.io/metadata.name` label alongside the
existing access label. On 2026-12-26 an isolated temporary Gateway using these
selectors accepted TCP and UDP routes from `gateway-demo-backend` and rejected
routes from another namespace that had the general access label. Five TCP
responses matched the existing demo baseline, and five UDP DNS queries returned
`NOERROR` through the temporary Gateway's IPv4 NodePorts. The other namespace's
Services had no endpoints, and the DNS queries did not independently verify
backend identity. The temporary routes and namespaces were submitted for
deletion.

Flux then applied the shared Gateway change at revision `deeb4c5`. The demo
TCP and UDP routes remained accepted at their observed generations. Using the
test ServiceAccount, TCP and UDP probe routes in the generally allowed
`gateway-demo` namespace were both rejected with `NotAllowedByListeners`.
Their temporary Service had no endpoints. The demo TCP response matched the
web pod's index file, a UDP DNS query returned `NOERROR`, and the HTTP route
returned 200 through control-1's IPv4 NodePorts. The probes and Service were
submitted for deletion. This does not verify UDP backend identity, other
paths, or TCP/UDP revocation after label removal.

The platform must assign separate listeners and ports to other namespaces; this
configuration does not automatically provision them. Route creation can succeed
even when the Gateway rejects attachment, so verify route status and traffic,
including revocation behavior. Protect Gateway and namespace management with
RBAC, including namespace creation and deletion; ownership assumes a namespace
belongs to one trusted team.

To check the demo delegation from the repository root, using an administrator
kubeconfig for the intended cluster:

```bash
bash tests/gateway-demo/verify-delegation.sh
kubectl -n gateway-demo get httproute web -o yaml
```

The verification script only reads resources and checks authorization; its
caller must be allowed to impersonate the ServiceAccount and its groups.
It checks expected grants and selected denials, and reports API and
impersonation errors rather than treating them as denials. Broader existing
RBAC can add privileges, so a failed denial needs investigation. Passing these
spot checks does not establish that every possible privilege is denied.
The `namespaces` warnings are expected because Namespaces are cluster-scoped.
Check the route's `Accepted` and `ResolvedRefs` conditions and their observed
generation separately; RBAC permission alone does not prove route attachment
or traffic flow. The Nix flake check validates the rendered demo RBAC and tests
the checker with a mock, not against a running cluster.

The namespace selector alone does not enforce hostname ownership, and the
admission policy does not retroactively check existing routes. The two
existing TCP and UDP listeners have individual namespace selectors; this
does not provide automatic tenant port allocation or general isolation.
Restrict tenant access to their own namespaces, the Gateway, namespace labels,
admission resources and alternative attachment mechanisms such as ListenerSets.
Verify real tenant identities and effective RBAC before onboarding teams; the
policy alone is not production tenant isolation.

The DNS demo grants `NET_BIND_SERVICE` because the CoreDNS image has that
file capability; without it the container failed to start. A live Deployment
patch with this capability rolled out successfully on 2026-12-17. All three
demo routes reported Accepted and ResolvedRefs. A TCP NodePort request from
control-1 reached nginx, but HTTP NodePort requests from control-1 and a pod
timed out. Hubble showed the HTTP proxy's SYN reaching nginx and nginx's
SYN-ACK being forwarded back. A packet capture on control-1 showed repeated
SYN-ACKs looping between `cilium_host` and `cilium_net`. After deploying the
IPv4 reverse-path-filter exception, local Gateway NodePort requests returned
HTTP 200 on four nodes, while worker-1 returned 503 with a same-node backend.
After deploying the local-pod exception on worker-1, its HTTP request also
returned 200. The operator reported switching the remaining nodes; local
IPv4 and IPv6 Gateway NodePort requests then returned HTTP 200 on all five
nodes. These local requests do not verify IPv6 proxy-to-backend traffic.
An external IPv6 NodePort request reached control-1 after IPv6 was enabled
on the client, but HTTP timed out. A temporary reverse-path-filter exception
for that client's TCP traffic restored HTTP 200; a narrower exception requiring
the Cilium proxy mark and a transparent socket also worked. Both temporary
rules were removed. A temporary mark-free reverse-path check also restored
HTTP 200. After deploying a generalized version on control-1, the external
IPv6 NodePort request returned HTTP 200. The operator reported switching the
other nodes; external IPv6 NodePort requests then returned HTTP 200 on all
five nodes. The LoadBalancer path remains unverified.
A simpler reverse-path configuration was tested temporarily with IPv4 and
IPv6 HTTP traffic, including an IPv6 backend and an external IPv6 client.
It is configured in the repository but not yet deployed persistently; see
the [Kubernetes networking layer](../kubernetes-network/README.md).
A UDP NodePort DNS query from control-1 reached the demo CoreDNS backend and
returned `NOERROR`. A route in an unlabeled temporary namespace was rejected with
`NotAllowedByListeners`; enforcement of label ownership by RBAC remains
unverified.

## Intended change

Verify Cilium's implementation with HTTP, TCP and UDP traffic, namespace
restrictions, HTTPS and cross-namespace references. Cilium 1.20 documents
support for these route types and ReferenceGrant; the running cluster must
still demonstrate them.

The Gateway Service now has `198.18.0.1`; FRR has five kernel next hops and
an HTTP request from the FRR VM returned 200. This does not verify external
access. The former `bgp-gateway-http-k8s-lb-1` target prepared an IPv4
port `18080` HAProxy listener to that address and opened that port on the VM.
The prepared normal load-balancer target retains this listener. A temporary
activation returned HTTP 200 and was rolled back; a subsequent persistent
activation also returned HTTP 200 from the LB VM. On 2026-12-29 a Windows
client received HTTP 200 with the Shores Gateway hostname over public IPv4
port 18080; an unmatched hostname returned 404. The client received an
Envoy response, but the CloudStack forwarding rule was not independently
inspected.
If CloudStack forwards a public port to it, all eligible routes on the shared
HTTP listener can be reached, not just Shores.

Nginx Proxy Manager remains the current HTTP/HTTPS edge. External TCP/UDP
paths and public HTTPS for the Gateway remain unverified. Prove an existing
Ingress migration has zero downtime with a continuous load test.

See [Ingress NGINX](../../../platform/ingress-nginx/helmrelease.yaml)
and [application resources](../../../platform/reconciliation/apps/kustomization.yaml).
