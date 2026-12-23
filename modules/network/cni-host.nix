{ ... }:
{
  # NixOS Kubernetes roles enable Flannel by default; install the selected CNI separately.
  services.kubernetes.flannel.enable = false;

  # Keep external CNI files outside the paths NixOS clears or manages.
  virtualisation.containerd.settings.plugins."io.containerd.grpc.v1.cri".cni = {
    bin_dir = "/var/lib/cni/bin";
    conf_dir = "/var/lib/cni/net.d";
  };
}
