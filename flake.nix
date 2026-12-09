{
  description = "NixOS Kubernetes fleet on Apache CloudStack";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/7dcdd87373d72e7a2173e4db02e20d3d7f495cfd";
  inputs.sops-nix = {
    url = "github:Mic92/sops-nix";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, sops-nix }:
    let
      system = "x86_64-linux";
      vars = import ./cluster-vars.nix;
      hw = name: ./hosts + "/${name}/hardware-configuration.nix";
      mkHost = name: host: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit vars host name; };
        modules = [
          sops-nix.nixosModules.sops
          ./modules/base.nix
          ./modules/firewall.nix
          ./modules/calico.nix
          (./modules + "/${host.role}.nix")
        ] ++ nixpkgs.lib.optional (builtins.pathExists (hw name)) (hw name);
      };
    in {
      nixosConfigurations = nixpkgs.lib.mapAttrs mkHost vars.hosts;
      checks.${system} = nixpkgs.lib.mapAttrs
        (_: c: c.config.system.build.toplevel) self.nixosConfigurations;
    };
}
