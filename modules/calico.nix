{ ... }:
{
  imports = [ ./cni-host.nix ];

  # Preserve pod-to-host access for Kubernetes services. Apply Calico host
  # endpoint policy separately before tightening this trust boundary.
  networking.firewall.trustedInterfaces = [ "cali+" ];
}
