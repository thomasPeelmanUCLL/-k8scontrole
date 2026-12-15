set -euo pipefail
umask 077

dir=$(mktemp -d)
declare -a pids

cleanup() {
  result=$?
  for node in 1 2 3; do
    pid=${pids[$node]:-}
    if [ -n "$pid" ]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  if [ "$result" -ne 0 ]; then
    for node in 1 2 3; do
      if [ -f "$dir/etcd-$node.log" ]; then
        echo "=== etcd-$node ===" >&2
        tail -n 100 "$dir/etcd-$node.log" >&2
      fi
    done
  fi
}
trap cleanup EXIT

openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=EtcdTestCA \
  -addext 'basicConstraints=critical,CA:TRUE' \
  -keyout "$dir/ca-key.pem" -out "$dir/ca.pem" >/dev/null 2>&1
printf 'subjectAltName=IP:127.0.0.1\nextendedKeyUsage=serverAuth,clientAuth\n' > "$dir/cert.ext"

issue_cert() {
  local node=$1
  openssl req -new -newkey rsa:2048 -nodes -subj /CN=k8s-control-1 \
    -keyout "$dir/node-$node-key.pem" -out "$dir/node-$node.csr" >/dev/null 2>&1
  openssl x509 -req -in "$dir/node-$node.csr" -CA "$dir/ca.pem" \
    -CAkey "$dir/ca-key.pem" -CAcreateserial -days 1 -extfile "$dir/cert.ext" \
    -out "$dir/node-$node.pem" >/dev/null 2>&1
}
for node in 1 2 3; do issue_cert "$node"; done

ctl() {
  local endpoint=$1
  shift
  etcdctl --endpoints="$endpoint" --cacert="$dir/ca.pem" \
    --cert="$dir/node-1.pem" --key="$dir/node-1-key.pem" \
    --dial-timeout=5s --command-timeout=15s "$@"
}

start_node() {
  local node=$1 state=$2 cluster=$3 advertised=$4 peers=$5
  local client_port=$((node * 10000 + 2379))
  etcd --name="k8s-control-$node" --data-dir="$dir/data-$node" \
    --listen-client-urls="https://127.0.0.1:$client_port" \
    --advertise-client-urls="https://127.0.0.1:$client_port" \
    --cert-file="$dir/node-$node.pem" --key-file="$dir/node-$node-key.pem" \
    --trusted-ca-file="$dir/ca.pem" --client-cert-auth \
    --listen-peer-urls="$peers" --initial-advertise-peer-urls="$advertised" \
    --peer-cert-file="$dir/node-$node.pem" --peer-key-file="$dir/node-$node-key.pem" \
    --peer-trusted-ca-file="$dir/ca.pem" --peer-client-cert-auth \
    --initial-cluster="$cluster" --initial-cluster-state="$state" \
    --initial-cluster-token=etcd-test >"$dir/etcd-$node.log" 2>&1 &
  pids[$node]=$!
}

stop_node() {
  local node=$1
  kill "${pids[$node]}"
  wait "${pids[$node]}" || true
  pids[$node]=
}

wait_healthy() {
  local endpoint=$1
  for _ in $(seq 1 60); do
    if ctl "$endpoint" endpoint health >/dev/null 2>&1; then return; fi
    sleep 1
  done
  echo "Timed out waiting for $endpoint" >&2
  return 1
}

wait_data() {
  local endpoint=$1
  for _ in $(seq 1 60); do
    if [ "$(ctl "$endpoint" get /migration-test --consistency=s --print-value-only 2>/dev/null || true)" = preserved ]; then
      return
    fi
    sleep 1
  done
  echo "Timed out waiting for learner data at $endpoint" >&2
  return 1
}

add_learner() {
  local endpoint=$1 name=$2 peer=$3 members line add_status
  for _ in $(seq 1 60); do
    if ctl "$endpoint" member add "$name" --peer-urls="$peer" --learner >"$dir/add.log" 2>&1; then
      add_status=success
    else
      add_status=failed
    fi
    if ! members=$(ctl "$endpoint" member list); then
      cat "$dir/add.log" >&2
      echo "Cannot confirm membership after adding $name" >&2
      return 1
    fi
    line=$(printf '%s\n' "$members" | grep -F "$peer" || true)
    if [ -n "$line" ]; then
      case "$line" in
        *", true") printf '%s\n' "$line" | cut -d, -f1; return ;;
        *) echo "Unexpected membership for $peer: $line" >&2; return 1 ;;
      esac
    fi
    if [ "$add_status" = success ]; then
      echo "Added member $peer is missing from the membership list" >&2
      return 1
    fi
    if ! grep -Fq 'unhealthy cluster' "$dir/add.log"; then
      cat "$dir/add.log" >&2
      return 1
    fi
    sleep 1
  done
  cat "$dir/add.log" >&2
  echo "Timed out adding $name" >&2
  return 1
}

promote() {
  local endpoint=$1 member=$2 members state
  for _ in $(seq 1 60); do
    if ctl "$endpoint" member promote "$member" >"$dir/promote.log" 2>&1; then return; fi
    if ! members=$(ctl "$endpoint" member list); then
      cat "$dir/promote.log" >&2
      echo "Cannot confirm membership after promotion failed" >&2
      return 1
    fi
    state=$(printf '%s\n' "$members" | awk -F, -v id="$member" '$1 == id { gsub(/[[:space:]]/, "", $NF); print $NF }')
    if [ "$state" = false ]; then
      echo "Promotion completed despite the client error"
      return
    fi
    if [ "$state" != true ]; then
      cat "$dir/promote.log" >&2
      echo "Cannot identify learner $member" >&2
      return 1
    fi
    if ! grep -Eq 'in sync|context deadline exceeded|DeadlineExceeded' "$dir/promote.log"; then
      cat "$dir/promote.log" >&2
      return 1
    fi
    sleep 1
  done
  cat "$dir/promote.log" >&2
  echo "Timed out promoting member $member" >&2
  return 1
}

ep1=https://127.0.0.1:12379
ep2=https://127.0.0.1:22379
ep3=https://127.0.0.1:32379
old=https://127.0.0.1:2380
peer1=https://127.0.0.1:12380
peer2=https://127.0.0.1:22380
peer3=https://127.0.0.1:32380
cluster1="k8s-control-1=$peer1"
cluster2="$cluster1,k8s-control-2=$peer2"
cluster3="$cluster2,k8s-control-3=$peer3"

start_node 1 new "k8s-control-1=$old" "$old" "$old,$peer1"
wait_healthy "$ep1"
ctl "$ep1" put /migration-test preserved >/dev/null
member1=$(ctl "$ep1" member list | cut -d, -f1)
ctl "$ep1" member update "$member1" --peer-urls="$peer1" >/dev/null
stop_node 1
start_node 1 existing "$cluster1" "$peer1" "$old,$peer1"
wait_healthy "$ep1"
test "$(ctl "$ep1" get /migration-test --print-value-only)" = preserved
ctl "$ep1" member list | grep -F "$peer1" >/dev/null

member2=$(add_learner "$ep1" k8s-control-2 "$peer2")
test -n "$member2"
start_node 2 existing "$cluster2" "$peer2" "$peer2"
wait_data "$ep2"
promote "$ep1" "$member2"
wait_healthy "$ep2"

member3=$(add_learner "$ep1" k8s-control-3 "$peer3")
test -n "$member3"
start_node 3 existing "$cluster3" "$peer3" "$peer3"
wait_data "$ep3"
promote "$ep1" "$member3"
wait_healthy "$ep3"
test "$(ctl "$ep1" member list | wc -l)" -eq 3
test "$(ctl "$ep1" member list | grep -c 'false$')" -eq 3

stop_node 2
ctl "$ep1" put /during-restart quorum >/dev/null
first_serial=$(openssl x509 -in "$dir/node-2.pem" -noout -serial)
issue_cert 2
test "$first_serial" != "$(openssl x509 -in "$dir/node-2.pem" -noout -serial)"
start_node 2 existing "$cluster3" "$peer2" "$peer2"
wait_healthy "$ep2"
test "$(ctl "$ep2" get /during-restart --print-value-only)" = quorum

stop_node 1
ctl "$ep2" put /primary-restart quorum >/dev/null
start_node 1 existing "$cluster3" "$peer1" "$old,$peer1"
wait_healthy "$ep1"
test "$(ctl "$ep1" get /primary-restart --print-value-only)" = quorum
ctl "$ep1,$ep2,$ep3" endpoint health
