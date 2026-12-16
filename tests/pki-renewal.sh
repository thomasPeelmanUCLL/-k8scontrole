set -euo pipefail
umask 077
testdir="$TMPDIR/pki-renewal"
mkdir -m 700 "$testdir" "$testdir/specs"
cd "$testdir"

port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=PKITestCA \
  -keyout ca-key.pem -out ca.pem >/dev/null 2>&1
openssl req -newkey rsa:2048 -nodes -subj /CN=localhost \
  -keyout server-key.pem -out server.csr >/dev/null 2>&1
printf 'subjectAltName=IP:127.0.0.1\nextendedKeyUsage=serverAuth\n' > server.ext
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca-key.pem -CAcreateserial \
  -days 1 -extfile server.ext -out server.pem >/dev/null 2>&1
printf '0123456789abcdef0123456789abcdef' > token
jq -n --arg token "$testdir/token" \
  '{signing:{profiles:{default:{usages:["digital signature"],auth_key:"default",expiry:"1h"}}},auth_keys:{default:{type:"standard",key:("file:"+$token)}}}' > cfssl.json
jq --arg remote "https://127.0.0.1:$port" --arg ca "$testdir/ca.pem" \
  --arg token "$testdir/token" --arg cert "$testdir/client.pem" \
  --arg key "$testdir/client-key.pem" --arg owner "$(id -un)" --arg group "$(id -gn)" \
  '.action="" | .authority.remote=$remote | .authority.root_ca=$ca | .authority.auth_key_file=$token | .certificate.path=$cert | .private_key.path=$key | .private_key.owner=$owner | .private_key.group=$group' \
  "$spec" > specs/kubeletClient.json
jq -n --arg dir "$testdir/specs" \
  '{dir:$dir,default_remote:"127.0.0.1:8888",svcmgr:"command",before:"72h",interval:"1s",metricsAddress:"127.0.0.1",metricsPort:0}' > certmgr.json

cleanup() {
  result=$?
  if [ -n "${manager:-}" ]; then wait "$manager" 2>/dev/null || true; fi
  if [ -n "${server:-}" ]; then wait "$server" 2>/dev/null || true; fi
  if [ "$result" -ne 0 ]; then
    test ! -f cfssl.log || cat cfssl.log
    test ! -f certmgr.log || cat certmgr.log
  fi
}
trap cleanup EXIT

timeout 120s cfssl serve -address 127.0.0.1 -port "$port" -ca "$testdir/ca.pem" \
  -ca-key "$testdir/ca-key.pem" -tls-cert "$testdir/server.pem" \
  -tls-key "$testdir/server-key.pem" -config "$testdir/cfssl.json" >cfssl.log 2>&1 &
server=$!
for attempt in $(seq 1 50); do
  if curl -sf --cacert ca.pem -d '{"profile":"default"}' "https://127.0.0.1:$port/api/v1/cfssl/info" >/dev/null; then break; fi
  sleep .1
done
curl -sf --cacert ca.pem -d '{"profile":"default"}' "https://127.0.0.1:$port/api/v1/cfssl/info" >/dev/null
if curl -sf -d '{"profile":"default"}' "https://127.0.0.1:$port/api/v1/cfssl/info" >/dev/null 2>&1; then
  echo "Untrusted CA unexpectedly accepted" >&2
  exit 1
fi

timeout 55s certmgr -f "$testdir/certmgr.json" >certmgr.log 2>&1 &
manager=$!
for attempt in $(seq 1 200); do
  test -s client.pem && break
  sleep .25
done
test -s client.pem
openssl verify -CAfile ca.pem client.pem >/dev/null
openssl x509 -in client.pem -noout -subject | grep -q 'system:node:k8s-control-2'
first=$(openssl x509 -in client.pem -noout -serial)
renewed=false
for attempt in $(seq 1 30); do
  sleep 1
  if second=$(openssl x509 -in client.pem -noout -serial 2>/dev/null) && [ "$first" != "$second" ]; then
    renewed=true
    break
  fi
done
test "$renewed" = true
wait "$manager" || test "$?" -eq 124
manager=

printf 'fedcba9876543210fedcba9876543210' > wrong-token
jq --arg token "$testdir/wrong-token" --arg cert "$testdir/denied.pem" --arg key "$testdir/denied-key.pem" \
  '.authority.auth_key_file=$token | .certificate.path=$cert | .private_key.path=$key' \
  specs/kubeletClient.json > specs/invalid.json
mv specs/invalid.json specs/kubeletClient.json
timeout 20s certmgr -f "$testdir/certmgr.json" >>certmgr.log 2>&1 &
manager=$!
wait "$manager" || test "$?" -eq 124
manager=
test ! -e denied.pem
test ! -e denied-key.pem
wait "$server" || test "$?" -eq 124
server=
