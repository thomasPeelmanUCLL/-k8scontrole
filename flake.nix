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
        ] ++ nixpkgs.lib.optional (builtins.hasAttr name vars.plannedControlPlanes)
          ./modules/control-plane-pki-only.nix
          ++ nixpkgs.lib.optional (builtins.pathExists (hw name)) (hw name);
      };
      lb = vars.apiLoadBalancer;
      mkLoadBalancer = hardware: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit vars; name = lb.name; host = lb; };
        modules = [ ./modules/base.nix ./modules/load-balancer.nix hardware ];
      };
      mkActiveHost = name: host:
        (mkHost name host).extendModules {
          modules = [
            ./modules/etcd-member.nix
            ./modules/control-plane-api-stage.nix
            ./modules/control-plane-controller-stage.nix
            ({ lib, ... }: {
              services.kubernetes.apiserver.extraOpts =
                lib.mkForce "--endpoint-reconciler-type=lease";
              systemd.services = lib.genAttrs
                ([ "kubelet" ] ++ lib.optional (!(host.disableKubeProxy or false)) "kube-proxy") (_: {
                  enable = lib.mkOverride 40 true;
                  requires = [ "kube-certmgr-bootstrap.service" ];
                  wants = [ "certmgr.service" ];
                  after = [ "kube-certmgr-bootstrap.service" "certmgr.service" ];
                });
            })
          ];
        };
    in {
      nixosConfigurations =
        (nixpkgs.lib.mapAttrs
          (name: host:
            if builtins.hasAttr name vars.plannedControlPlanes then
              mkActiveHost name host
            else if name == vars.cfsslIssuerHost then
              (mkHost name host).extendModules {
                modules = [ ./modules/etcd-peer-preparation.nix ];
              }
            else mkHost name host)
          flakeHosts)
        // {
          kube-proxy-free-canary-k8s-worker-1 =
            (mkHost "k8s-worker-1" vars.hosts.k8s-worker-1).extendModules {
              modules = [
                ({ lib, ... }: {
                  services.kubernetes.proxy.enable = lib.mkForce false;
                })
              ];
            };
        }
        // nixpkgs.lib.optionalAttrs (builtins.pathExists (hw lb.name)) {
          ${lb.name} = mkLoadBalancer (hw lb.name);
          bgp-router-stage-k8s-lb-1 =
            (mkLoadBalancer (hw lb.name)).extendModules {
              modules = [ ./modules/bgp-router-stage.nix ];
            };
          api-ha-stage-k8s-lb-1 =
            (mkLoadBalancer (hw lb.name)).extendModules {
              modules = [
                ./modules/bgp-router-stage.nix
                { k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.plannedControlPlanes; }
              ];
            };
        };
      checks.${system} = import ./tests/flake-checks.nix {
        inherit self nixpkgs system vars flakeHosts lb mkHost mkActiveHost mkLoadBalancer;
      };
    };
}
