#!/usr/bin/env bash
set -eu

if [ "$#" -ne 2 ]; then
  echo "Usage: $0 PREFIX TARGET_NEXTHOP" >&2
  exit 2
fi

prefix=$1
target=$2
case "$target" in
  ''|*[!0-9.]*)
    echo "Target nexthop must be an IPv4 address" >&2
    exit 2
    ;;
esac

printf 'timestamp_utc,route_present,target_present,next_hops\n'
while :; do
  if ! route=$(ip -4 route show exact "$prefix"); then
    echo "Failed to read the route for $prefix" >&2
    exit 1
  fi
  timestamp=$(date -u '+%Y-%m-%dT%H:%M:%S.%NZ')
  hops=$(printf '%s\n' "$route" | awk '{
    for (i = 1; i < NF; i++) {
      if ($i == "via") printf "%s ", $(i + 1)
    }
  }')
  route_present=0
  target_present=0
  if [ -n "$route" ]; then
    route_present=1
  fi
  case " $hops" in
    *" $target "*) target_present=1 ;;
  esac
  printf '%s,%s,%s,"%s"\n' "$timestamp" "$route_present" "$target_present" "$hops"
  sleep 0.2
done
