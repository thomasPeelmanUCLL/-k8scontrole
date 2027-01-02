args@{ self, nixpkgs, ... }:

nixpkgs.lib.mapAttrs
  (_: c: c.config.system.build.toplevel)
  self.nixosConfigurations
// import ./checks/kubernetes.nix args
// import ./checks/gateway-demo.nix args
// import ./checks/flux-scoping.nix args
// import ./checks/nix-gc.nix args
// import ./checks/networking.nix args
// import ./checks/policy-audit.nix args
// import ./checks/kyverno.nix args
// import ./checks/radar.nix args
// import ./checks/etcd.nix args
// import ./checks/pki.nix args
