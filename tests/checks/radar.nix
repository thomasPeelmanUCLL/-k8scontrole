{ nixpkgs, system, ... }:

let
  pkgs = nixpkgs.legacyPackages.${system};
  python = pkgs.python3.withPackages (packages: [ packages.pyyaml ]);
  chart = pkgs.fetchurl {
    url = "https://github.com/skyhook-io/helm-charts/releases/download/radar-1.25.1/radar-1.25.1.tgz";
    sha256 = "b17279b9ad6f09251966d96f7eb2d1d2d42533550522df23942537f3e834ef71";
  };
in
{
  radar-configuration = pkgs.runCommand "radar-configuration" {
    nativeBuildInputs = [ pkgs.kubernetes-helm pkgs.kubectl python ];
  } ''
    python ${../radar/test_configuration.py} ${../../platform} ${chart}
    touch "$out"
  '';
}
