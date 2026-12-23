#!/usr/bin/env bash
set -euo pipefail

profile=$1
booted_link=$2
pending=$3

if [[ -e "$pending" ]]; then
  "$profile/bin/switch-to-configuration" boot
  rm -- "$pending"
fi

current_link=$(readlink -- "$profile")
current_name=${current_link##*/}
if [[ ! $current_name =~ ^system-([0-9]+)-link$ ]]; then
  echo "Cannot identify current system generation: $current_link" >&2
  exit 1
fi
current=$((10#${BASH_REMATCH[1]}))
if [[ ! -e $booted_link ]]; then
  echo "Booted system link is missing: $booted_link" >&2
  exit 1
fi
booted=$(readlink -f -- "$booted_link")

shopt -s nullglob
links=("$profile"-*-link)
if ((${#links[@]} == 0)); then
  echo "No system generations found for $profile" >&2
  exit 1
fi
mapfile -t links < <(printf '%s\n' "${links[@]}" | sort -Vr)

retained=0
booted_retained=false
remove=()
for link in "${links[@]}"; do
  if [[ ! -e $link ]]; then
    echo "Broken system generation link: $link" >&2
    exit 1
  fi
  number=${link#"$profile"-}
  number=${number%-link}
  if [[ ! $number =~ ^[0-9]+$ ]]; then
    echo "Invalid system generation link: $link" >&2
    exit 1
  fi
  if ((10#$number > current)); then
    keep=true
  elif ((retained < 3)); then
    keep=true
    retained=$((retained + 1))
  else
    keep=false
  fi
  if [[ $(readlink -f -- "$link") == "$booted" && ( $keep == true || $booted_retained == false ) ]]; then
    keep=true
    booted_retained=true
  fi
  if [[ $keep == false ]]; then
    remove+=("$number")
  fi
done

if [[ $booted_retained != true ]]; then
  if ! roots=$(nix-store --query --roots "$booted"); then
    echo "Cannot verify garbage-collection roots for the booted system; refusing cleanup" >&2
    exit 1
  fi
  while IFS= read -r root; do
    if [[ $root == "$booted_link -> $booted" ]]; then
      booted_retained=true
      break
    fi
  done <<< "$roots"
  if [[ $booted_retained != true ]]; then
    echo "Booted system is neither a retained generation nor a verified runtime root; refusing cleanup" >&2
    exit 1
  fi
fi

if ((${#remove[@]} > 0)); then
  if [[ $(readlink -- "$profile") != "$current_link" ]]; then
    echo "System profile changed during cleanup; refusing to prune" >&2
    exit 1
  fi
  mkdir -p -- "${pending%/*}"
  touch -- "$pending"
  nix-env --profile "$profile" --delete-generations "${remove[@]}"
  "$profile/bin/switch-to-configuration" boot
  rm -- "$pending"
fi
