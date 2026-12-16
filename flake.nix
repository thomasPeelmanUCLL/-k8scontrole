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
      etcdMemberTargets = nixpkgs.lib.mapAttrs'
        (name: host: nixpkgs.lib.nameValuePair "etcd-member-${name}"
          ((mkHost name (host // { role = "control-plane"; })).extendModules {
            modules = [ ./modules/etcd-member.nix ];
          }))
        vars.plannedControlPlanes;
      apiStageTargets = nixpkgs.lib.mapAttrs'
        (name: host: nixpkgs.lib.nameValuePair "api-stage-${name}"
          ((mkHost name (host // { role = "control-plane"; })).extendModules {
            modules = [ ./modules/etcd-member.nix ./modules/control-plane-api-stage.nix ];
          }))
        vars.plannedControlPlanes;
      controllerStageTargets = nixpkgs.lib.mapAttrs'
        (name: host: nixpkgs.lib.nameValuePair "controller-stage-${name}"
          ((mkHost name (host // { role = "control-plane"; })).extendModules {
            modules = [
              ./modules/etcd-member.nix
              ./modules/control-plane-api-stage.nix
              ./modules/control-plane-controller-stage.nix
            ];
          }))
        vars.plannedControlPlanes;
      nodeStageTargets = nixpkgs.lib.mapAttrs'
        (name: _: nixpkgs.lib.nameValuePair "node-stage-${name}"
          (controllerStageTargets."controller-stage-${name}".extendModules {
            modules = [
              ({ lib, ... }: {
                systemd.services = lib.genAttrs [ "kubelet" "kube-proxy" ] (_: {
                  enable = lib.mkOverride 40 true;
                  requires = [ "kube-certmgr-bootstrap.service" ];
                  wants = [ "certmgr.service" ];
                  after = [ "kube-certmgr-bootstrap.service" "certmgr.service" ];
                });
              })
            ];
          }))
        vars.plannedControlPlanes;
      activeApiTargets = nixpkgs.lib.mapAttrs'
        (name: _: nixpkgs.lib.nameValuePair "api-active-${name}"
          (nodeStageTargets."node-stage-${name}".extendModules {
            modules = [
              ({ lib, ... }: {
                services.kubernetes.apiserver.extraOpts =
                  lib.mkForce "--endpoint-reconciler-type=lease";
              })
            ];
          }))
        vars.plannedControlPlanes;
    in {
      # Planned control planes must not be activated prematurely.
      nixosConfigurations =
        (nixpkgs.lib.mapAttrs
          (name: host: mkHost name host)
          flakeHosts)
        // {
          etcd-peer-prep-k8s-control-1 =
            (mkHost "k8s-control-1" vars.hosts.k8s-control-1).extendModules {
              modules = [ ./modules/etcd-peer-preparation.nix ];
            };
        }
        // etcdMemberTargets
        // apiStageTargets
        // controllerStageTargets
        // nodeStageTargets
        // activeApiTargets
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
        inherit self nixpkgs system vars flakeHosts lb mkLoadBalancer;
      };
    };
}
