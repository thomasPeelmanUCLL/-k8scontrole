{ ... }:
{
  # NixOS Kubernetes roles enable Flannel by default; Calico is installed by Flux.
  services.kubernetes.flannel.enable = false;

  # Preserve pod-to-host access for Kubernetes services. Apply Calico host
  # endpoint policy separately before tightening this trust boundary.
  networking.firewall.trustedInterfaces = [ "cali+" ];
}
