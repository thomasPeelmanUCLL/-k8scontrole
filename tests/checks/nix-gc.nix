{ self, nixpkgs, system, ... }:
let
  pkgs = nixpkgs.legacyPackages.${system};
  hosts = [
    "k8s-control-1"
    "k8s-control-2"
    "k8s-control-3"
    "k8s-worker-1"
    "k8s-worker-2"
    "k8s-lb-1"
  ];
  configs = map (name: self.nixosConfigurations.${name}.config) hosts;
  schedules = map (cfg: cfg.nix.gc.dates) configs;
in
{
  nix-gc-safety =
    assert builtins.all (cfg:
      cfg.nix.gc.automatic
      && cfg.nix.gc.options == ""
      && !cfg.nix.gc.persistent
      && cfg.nix.gc.randomizedDelaySec == "10min"
      && cfg.systemd.services.nix-gc.serviceConfig.IOSchedulingClass == "idle"
    ) configs;
    assert builtins.length (nixpkgs.lib.unique schedules) == builtins.length hosts;
    pkgs.runCommand "nix-gc-safety" { nativeBuildInputs = [ pkgs.bash pkgs.coreutils ]; } ''
      set -euo pipefail
      mkdir -p mock
      export TEST_LOG="$PWD/log"
      export PATH="$PWD/mock:$PATH"
      cat > mock/nix-env <<'EOF'
      #!${pkgs.bash}/bin/bash
      set -eu
      profile=$2
      shift 3
      echo "DELETE $*" >> "$TEST_LOG"
      for generation in "$@"; do
        rm -- "$profile-$generation-link"
      done
      EOF
      chmod +x mock/nix-env

      cat > mock/nix-store <<'EOF'
      #!${pkgs.bash}/bin/bash
      set -eu
      test "$1" = --query
      test "$2" = --roots
      case "$TEST_ROOT_MODE" in
        present) printf '%s -> %s\n' "$TEST_BOOTED_LINK" "$3" ;;
        absent) printf '%s -> %s\n' /other/root "$3" ;;
        error) exit 1 ;;
      esac
      EOF
      chmod +x mock/nix-store

      make_case() {
        local dir=$1
        mkdir -p "$dir/profiles" "$dir/systems"
        for n in 1 2 3 4 5 6; do
          mkdir -p "$dir/systems/$n/bin"
          cat > "$dir/systems/$n/bin/switch-to-configuration" <<'EOF'
      #!${pkgs.bash}/bin/bash
      echo "BOOT $*" >> "$TEST_LOG"
      if [[ ''${FAIL_BOOT:-0} == 1 ]]; then exit 1; fi
      EOF
          chmod +x "$dir/systems/$n/bin/switch-to-configuration"
          ln -s "$dir/systems/$n" "$dir/profiles/system-$n-link"
        done
        ln -s system-5-link "$dir/profiles/system"
      }

      case1="$PWD/case1"
      make_case "$case1"
      ln -s "$case1/systems/3" "$case1/booted"
      bash ${../../modules/system/nix-gc-prune.sh} "$case1/profiles/system" "$case1/booted" "$case1/state/pending"
      grep -Fx 'DELETE 2 1' "$TEST_LOG"
      grep -Fx 'BOOT boot' "$TEST_LOG"
      test ! -e "$case1/profiles/system-1-link"
      test ! -e "$case1/profiles/system-2-link"
      for n in 3 4 5 6; do test -e "$case1/profiles/system-$n-link"; done
      test ! -e "$case1/state/pending"

      case2="$PWD/case2"
      make_case "$case2"
      ln -s "$case2/systems/2" "$case2/booted"
      : > "$TEST_LOG"
      bash ${../../modules/system/nix-gc-prune.sh} "$case2/profiles/system" "$case2/booted" "$case2/state/pending"
      grep -Fx 'DELETE 1' "$TEST_LOG"
      test ! -e "$case2/profiles/system-1-link"
      for n in 2 3 4 5 6; do test -e "$case2/profiles/system-$n-link"; done

      case3="$PWD/case3"
      make_case "$case3"
      ln -s "$case3/systems/3" "$case3/booted"
      : > "$TEST_LOG"
      export FAIL_BOOT=1
      if bash ${../../modules/system/nix-gc-prune.sh} "$case3/profiles/system" "$case3/booted" "$case3/state/pending"; then
        echo "Cleanup should fail when boot refresh fails" >&2
        exit 1
      fi
      test -e "$case3/state/pending"
      unset FAIL_BOOT
      bash ${../../modules/system/nix-gc-prune.sh} "$case3/profiles/system" "$case3/booted" "$case3/state/pending"
      test ! -e "$case3/state/pending"
      test "$(grep -c '^DELETE ' "$TEST_LOG")" = 1
      test "$(grep -c '^BOOT boot$' "$TEST_LOG")" = 2

      case4="$PWD/case4"
      mkdir -p "$case4/profiles"
      for n in 9 10 11 12 13 14 15; do
        ln -s "$case1/systems/5" "$case4/profiles/system-$n-link"
      done
      ln -s system-14-link "$case4/profiles/system"
      ln -s "$case1/systems/5" "$case4/booted"
      : > "$TEST_LOG"
      bash ${../../modules/system/nix-gc-prune.sh} "$case4/profiles/system" "$case4/booted" "$case4/state/pending"
      grep -Fx 'DELETE 11 10 9' "$TEST_LOG"
      for n in 12 13 14 15; do test -e "$case4/profiles/system-$n-link"; done

      case5="$PWD/case5"
      make_case "$case5"
      mkdir "$case5/other-system"
      ln -s "$case5/other-system" "$case5/booted"
      : > "$TEST_LOG"
      export TEST_BOOTED_LINK="$case5/booted"
      export TEST_ROOT_MODE=absent
      if bash ${../../modules/system/nix-gc-prune.sh} "$case5/profiles/system" "$case5/booted" "$case5/state/pending" 2> error; then
        echo "Cleanup should reject an unrooted booted system" >&2
        exit 1
      fi
      grep -F 'Booted system is neither a retained generation nor a verified runtime root' error
      test ! -s "$TEST_LOG"
      test -e "$case5/profiles/system-1-link"

      export TEST_ROOT_MODE=error
      if bash ${../../modules/system/nix-gc-prune.sh} "$case5/profiles/system" "$case5/booted" "$case5/state/pending" 2> error; then
        echo "Cleanup should reject a failed root query" >&2
        exit 1
      fi
      grep -F 'Cannot verify garbage-collection roots for the booted system' error
      test ! -s "$TEST_LOG"
      test -e "$case5/profiles/system-1-link"

      export TEST_ROOT_MODE=present
      bash ${../../modules/system/nix-gc-prune.sh} "$case5/profiles/system" "$case5/booted" "$case5/state/pending"
      grep -Fx 'DELETE 2 1' "$TEST_LOG"
      grep -Fx 'BOOT boot' "$TEST_LOG"
      test ! -e "$case5/profiles/system-1-link"
      test ! -e "$case5/profiles/system-2-link"
      for n in 3 4 5 6; do test -e "$case5/profiles/system-$n-link"; done
      touch "$out"
    '';
}
