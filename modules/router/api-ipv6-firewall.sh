#!/usr/bin/env bash
set -eu

iface=$1
destination=$2
port=$3
source_file=$4

if [[ ! -r "$source_file" ]]; then
  echo "API IPv6 source file is missing or unreadable; no API firewall rule added" >&2
  exit 1
fi

source_address=$(<"$source_file")
if [[ "$source_address" != *:* || "$source_address" == *[!0-9a-fA-F:]* ]]; then
  echo "API IPv6 source must be a single IPv6 address without a prefix" >&2
  exit 1
fi

ip6tables -A nixos-fw -i "$iface" -s "$source_address/128" -d "$destination" \
  -p tcp --dport "$port" -j nixos-fw-accept
