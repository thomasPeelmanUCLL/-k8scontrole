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
      stagedHosts = nixpkgs.lib.mapAttrs
        (_: host: host // { role = "control-plane"; })
        vars.plannedControlPlanes;
      flakeHosts = vars.hosts // stagedHosts;
      hw = name: ./hosts + "/${name}/hardware-configuration.nix";
      mkHost = name: host: cniModule: extraModules: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit vars host name; };
        modules = [
          sops-nix.nixosModules.sops
          ./modules/base.nix
          ./modules/firewall.nix
          cniModule
          (./modules + "/${host.role}.nix")
        ] ++ nixpkgs.lib.optional (builtins.pathExists (hw name)) (hw name)
          ++ extraModules;
      };
    in {
      # Planned control planes and Cilium-stage hosts are separate from the
      # active host configurations and must not be activated prematurely.
      nixosConfigurations =
        nixpkgs.lib.mapAttrs
          (name: host: mkHost name host ./modules/calico.nix [])
          flakeHosts
        // nixpkgs.lib.mapAttrs'
          (name: host: nixpkgs.lib.nameValuePair
            "cilium-stage-${name}"
            (mkHost name host ./modules/cilium-staged.nix []))
          vars.hosts;
      checks.${system} =
        nixpkgs.lib.mapAttrs
          (_: c: c.config.system.build.toplevel)
          self.nixosConfigurations
        // nixpkgs.lib.mapAttrs'
          (name: host: nixpkgs.lib.nameValuePair
            "pki-stage-${name}"
            (mkHost name host ./modules/calico.nix [ ./modules/pki-staged.nix ]).config.system.build.toplevel)
          vars.hosts;
    };
}
