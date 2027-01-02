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
      additionalControlPlaneHosts = nixpkgs.lib.mapAttrs
        (_: host: host // { role = "control-plane"; })
        vars.additionalControlPlanes;
      flakeHosts = vars.hosts // additionalControlPlaneHosts;
      hw = name: ./hosts + "/${name}/hardware-configuration.nix";
      mkHost = name: host: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit vars host name; };
        modules = [
          sops-nix.nixosModules.sops
          ./modules/system/base.nix
          ./modules/network/firewall.nix
          ./modules/network/cilium.nix
          ./modules/kubernetes/easy-certs-fix.nix
          (./modules/kubernetes + "/${host.role}.nix")
        ] ++ nixpkgs.lib.optional (builtins.hasAttr name vars.additionalControlPlanes)
          ./modules/kubernetes/control-plane-pki-only.nix
          ++ nixpkgs.lib.optional (builtins.pathExists (hw name)) (hw name);
      };
      lb = vars.apiLoadBalancer;
      mkLoadBalancer = hardware: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit vars; name = lb.name; host = lb; };
        modules = [ ./modules/system/base.nix ./modules/router/load-balancer.nix hardware ];
      };
      mkNfsWorker = name: (mkHost name vars.hosts.${name}).extendModules {
        modules = [ { boot.supportedFilesystems = [ "nfs" ]; } ];
      };
      mkActiveHost = name: host:
        (mkHost name host).extendModules {
          modules = [
            ./modules/kubernetes/etcd-member.nix
            ./modules/kubernetes/control-plane-api-stage.nix
            ./modules/kubernetes/control-plane-controller-stage.nix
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
            if builtins.hasAttr name vars.additionalControlPlanes then
              mkActiveHost name host
            else if name == vars.cfsslIssuerHost then
              (mkHost name host).extendModules {
                modules = [ ./modules/kubernetes/etcd-peer-preparation.nix ];
              }
            else mkHost name host)
          flakeHosts)
        // {
          k8s-storage-1 = (nixpkgs.lib.nixosSystem {
            inherit system;
            specialArgs = { inherit vars; };
            modules = [
              ./hosts/k8s-storage-1/hardware-configuration.nix
              ./modules/storage/bootstrap.nix
            ];
          }).extendModules {
            modules = [ ./modules/storage/nfs-stage.nix ];
          };
          k8s-worker-1 = (mkNfsWorker "k8s-worker-1").extendModules {
            modules = [ {
              fileSystems."/srv/prometheus" = {
                device = "/dev/disk/by-uuid/9fa5e1e2-0f21-4ebe-809a-dffcdc3d42ac";
                fsType = "ext4";
                options = [ "nofail" ];
              };
            } ];
          };
          k8s-worker-2 = mkNfsWorker "k8s-worker-2";
        }
        // nixpkgs.lib.optionalAttrs (builtins.pathExists (hw lb.name)) {
          ${lb.name} = (mkLoadBalancer (hw lb.name)).extendModules {
            modules = [
              ./modules/router/bgp-router-stage.nix
              {
                k8scontrole.apiExtraControlPlanes = builtins.attrNames vars.additionalControlPlanes;
                k8scontrole.bgpGatewayRouting = true;
                k8scontrole.gatewayVipHttpProxy = true;
                k8scontrole.gatewayVipIpv6HttpTest = true;
                k8scontrole.gatewayVipIpv6HttpsTest = true;
                k8scontrole.apiIpv6Proxy = true;
              }
            ];
          };
        };
      checks.${system} = import ./tests/flake-checks.nix {
        inherit self nixpkgs system vars flakeHosts lb mkHost mkActiveHost mkLoadBalancer;
      };
    };
}
