# nixos-k8s-fleet

NixOS + Kubernetes fleet on Apache CloudStack (ISW Cloud).

- Primary remote: GitLab (`git.iswleuven.be`). This GitHub repo is a standby mirror.
- CNI: Flannel, dual-stack (IPv4 + IPv6).
- GitOps: Flux, one path per cluster under `clusters/`.
- Updates: Renovate (runs on the primary only).

All host data lives in `cluster-vars.nix`. Adding a node = one entry in `hosts` plus `hosts/<name>/hardware-configuration.nix`.

Build and check everything: `nix flake check`.
