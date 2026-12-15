{
  description = "NixOS Kubernetes fleet on Apache CloudStack";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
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
      mkHost = name: host: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit vars host name; };
        modules = [
          sops-nix.nixosModules.sops
          ./modules/base.nix
          ./modules/firewall.nix
          ./modules/cilium.nix
          ./modules/easy-certs-fix.nix
          (./modules + "/${host.role}.nix")
        ] ++ nixpkgs.lib.optional (builtins.pathExists (hw name)) (hw name);
      };
      lb = vars.apiLoadBalancer;
      mkLoadBalancer = hardware: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit vars; name = lb.name; host = lb; };
        modules = [ ./modules/base.nix ./modules/load-balancer.nix hardware ];
      };
    in {
      # Planned control planes must not be activated prematurely.
      nixosConfigurations =
        (nixpkgs.lib.mapAttrs
          (name: host: mkHost name host)
          flakeHosts)
        // nixpkgs.lib.optionalAttrs (builtins.pathExists (hw lb.name)) {
          ${lb.name} = mkLoadBalancer (hw lb.name);
        };
      checks.${system} =
        nixpkgs.lib.mapAttrs
          (_: c: c.config.system.build.toplevel)
          self.nixosConfigurations
        // {
          load-balancer-config =
            let
              cfg = (mkLoadBalancer {
                fileSystems."/" = { device = "/dev/disk/by-label/test"; fsType = "ext4"; };
              }).config;
              pkgs = nixpkgs.legacyPackages.${system};
            in
            pkgs.runCommand "load-balancer-config" { nativeBuildInputs = [ pkgs.haproxy ]; }
              "haproxy -c -f ${cfg.system.build.toplevel}/etc/haproxy.cfg && touch $out";
          easy-certs-specs =
            let
              lib = nixpkgs.lib;
              validNode = name:
                let
                  cfg = self.nixosConfigurations.${name}.config;
                  validCert = certName:
                    let
                      cert = cfg.services.kubernetes.pki.certs.${certName};
                      request = cfg.services.certmgr.specs.${certName}.request;
                    in
                    request.CN == cert.CN
                    && request.hosts == lib.optional (!lib.hasPrefix "system:" cert.CN) cert.CN ++ cert.hosts;
                in
                lib.all validCert (builtins.attrNames cfg.services.kubernetes.pki.certs);
            in
            assert lib.all validNode (builtins.attrNames vars.hosts);
            nixpkgs.legacyPackages.${system}.runCommand "easy-certs-specs" { } "touch $out";
        };
    };
}
