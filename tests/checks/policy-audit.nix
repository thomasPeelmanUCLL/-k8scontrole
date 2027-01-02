{ nixpkgs, system, ... }:

let
  pkgs = nixpkgs.legacyPackages.${system};
  python = pkgs.python3.withPackages (packages: [ packages.pyyaml packages.cel-python ]);
in
{
  pod-hardening-audit = pkgs.runCommand "pod-hardening-audit" {
    nativeBuildInputs = [ pkgs.kubectl python ];
  } ''
    kubectl kustomize ${../../platform/policy-audit} > rendered.yaml
    python ${../policy-audit/test_policy.py} rendered.yaml
    touch "$out"
  '';
}
