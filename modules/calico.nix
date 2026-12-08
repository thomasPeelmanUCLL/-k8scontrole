{ ... }:
{
  # NixOS Kubernetes roles enable Flannel by default; Calico is installed by Flux.
  services.kubernetes.flannel.enable = false;

  # NixOS clears /opt/cni/bin at kubelet startup and manages /etc/cni/net.d.
  # Keep Calico's CNI files on persistent paths outside those directories.
  virtualisation.containerd.settings.plugins."io.containerd.grpc.v1.cri".cni = {
    bin_dir = "/var/lib/cni/bin";
    conf_dir = "/var/lib/cni/net.d";
  };

  # Preserve pod-to-host access for Kubernetes services. Apply Calico host
  # endpoint policy separately before tightening this trust boundary.
  networking.firewall.trustedInterfaces = [ "cali+" ];
}
