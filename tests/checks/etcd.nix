{ self, nixpkgs, system, vars, flakeHosts, lb, mkHost, mkActiveHost, mkLoadBalancer }:

{
  etcd-peer-preparation =
    let
       lib = nixpkgs.lib;
       current = (mkHost "k8s-control-1" vars.hosts.k8s-control-1).config;
       staged = self.nixosConfigurations.k8s-control-1.config;
       node = vars.hosts.k8s-control-1;
       rule = peer:
         "iptables -A nixos-fw -i ${node.iface or vars.iface} -s ${peer.ip4} -d ${node.ip4} -p tcp --dport 2380 -j nixos-fw-accept";
    in
    assert staged.services.etcd.listenPeerUrls == [
       "https://127.0.0.1:2380"
       "https://${node.ip4}:2380"
    ];
    assert staged.services.etcd.initialAdvertisePeerUrls == current.services.etcd.initialAdvertisePeerUrls;
    assert staged.services.etcd.initialCluster == current.services.etcd.initialCluster;
    assert staged.services.etcd.initialClusterState == current.services.etcd.initialClusterState;
    assert staged.services.etcd.listenClientUrls == current.services.etcd.listenClientUrls;
    assert staged.services.etcd.peerClientCertAuth;
    assert lib.all (peer: lib.hasInfix (rule peer) staged.networking.firewall.extraCommands)
       (builtins.attrValues vars.additionalControlPlanes);
    nixpkgs.legacyPackages.${system}.runCommand "etcd-peer-preparation" { } "touch $out";
  etcd-peer-preparation-runtime =
    let
       pkgs = nixpkgs.legacyPackages.${system};
    in
    pkgs.testers.runNixOSTest {
       name = "etcd-peer-preparation";
       nodes.machine = { lib, pkgs, ... }: {
         environment.systemPackages = with pkgs; [ curl etcd iproute2 openssl ];
         networking.firewall.backend = "iptables";
         services.etcd = {
           enable = true;
           name = "k8s-control-1";
           listenClientUrls = [ "http://127.0.0.1:2379" ];
           advertiseClientUrls = [ "http://127.0.0.1:2379" ];
           listenPeerUrls = [ "https://127.0.0.1:2380" ];
           initialAdvertisePeerUrls = [ "https://localhost:2380" ];
           initialCluster = [ "k8s-control-1=https://localhost:2380" ];
           peerClientCertAuth = true;
           peerTrustedCaFile = "/run/etcd-test/cert.pem";
           peerCertFile = "/run/etcd-test/cert.pem";
           peerKeyFile = "/run/etcd-test/key.pem";
         };
         systemd.services.etcd.wantedBy = lib.mkForce [ ];
         specialisation.peer.configuration = {
           _module.args = {
             name = lib.mkForce "k8s-control-1";
             host = { ip4 = "192.0.2.1"; iface = "etcd-test"; };
             vars = {
               cfsslIssuerHost = "k8s-control-1";
               iface = "etcd-test";
               additionalControlPlanes = {
                 k8s-control-2.ip4 = "192.0.2.2";
                 k8s-control-3.ip4 = "192.0.2.3";
               };
             };
           };
           imports = [ ../../modules/kubernetes/etcd-peer-preparation.nix ];
         };
       };
       testScript = ''
         machine.start()
         machine.succeed("set -e; ip netns add etcd-peer; ip link add etcd-test type veth peer name peer-test; ip link set peer-test netns etcd-peer; ip addr add 192.0.2.1/24 dev etcd-test; ip link set etcd-test up; ip -n etcd-peer link set lo up; ip -n etcd-peer addr add 192.0.2.2/24 dev peer-test; ip -n etcd-peer addr add 192.0.2.3/24 dev peer-test; ip -n etcd-peer addr add 192.0.2.4/24 dev peer-test; ip -n etcd-peer link set peer-test up")
         machine.succeed("set -e; mkdir -m 755 /run/etcd-test; openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost -addext 'subjectAltName=DNS:localhost,IP:127.0.0.1,IP:192.0.2.1,IP:192.0.2.2,IP:192.0.2.3,IP:192.0.2.4' -addext 'extendedKeyUsage=serverAuth,clientAuth' -keyout /run/etcd-test/key.pem -out /run/etcd-test/cert.pem >/dev/null 2>&1; chown etcd:etcd /run/etcd-test/key.pem")
         machine.succeed("systemctl start etcd.service")
         machine.wait_until_succeeds("etcdctl --endpoints=http://127.0.0.1:2379 endpoint health", timeout=180)
         machine.succeed("etcdctl --endpoints=http://127.0.0.1:2379 put /peer-preparation-test preserved")
         machine.fail("ip netns exec etcd-peer curl --http1.1 --noproxy '*' --interface 192.0.2.2 --connect-timeout 2 --max-time 5 --cacert /run/etcd-test/cert.pem --cert /run/etcd-test/cert.pem --key /run/etcd-test/key.pem https://192.0.2.1:2380/")
         machine.succeed("/run/current-system/specialisation/peer/bin/switch-to-configuration test", timeout=240)
         machine.wait_until_succeeds("etcdctl --endpoints=http://127.0.0.1:2379 endpoint health", timeout=180)
         machine.succeed("etcdctl --endpoints=http://127.0.0.1:2379 get /peer-preparation-test --print-value-only | grep -Fx preserved")
         for source in ["192.0.2.2", "192.0.2.3"]:
             status, output = machine.execute(f"ip netns exec etcd-peer curl --verbose --http1.1 --noproxy '*' --interface {source} --connect-timeout 5 --max-time 20 --cacert /run/etcd-test/cert.pem --cert /run/etcd-test/cert.pem --key /run/etcd-test/key.pem https://192.0.2.1:2380/ 2>&1")
             if status:
                 print(output)
                 print(machine.succeed("ip -br address; ip -n etcd-peer -br address; ip route get 192.0.2.2; iptables -nvL nixos-fw -x; iptables -t mangle -nvL nixos-fw-rpfilter -x"))
                 raise Exception("Allowed etcd peer could not connect")
         status, output = machine.execute("ip netns exec etcd-peer curl --http1.1 --noproxy '*' --interface 192.0.2.4 --connect-timeout 5 --max-time 10 --cacert /run/etcd-test/cert.pem --cert /run/etcd-test/cert.pem --key /run/etcd-test/key.pem https://192.0.2.1:2380/ 2>&1")
         assert status == 28 and "Connection timed out" in output, output
         machine.succeed("iptables -I nixos-fw 1 -i etcd-test -s 192.0.2.4 -d 192.0.2.1 -p tcp --dport 2380 -j nixos-fw-accept")
         machine.succeed("ip netns exec etcd-peer curl --http1.1 --noproxy '*' --interface 192.0.2.4 --connect-timeout 5 --max-time 20 --cacert /run/etcd-test/cert.pem --cert /run/etcd-test/cert.pem --key /run/etcd-test/key.pem https://192.0.2.1:2380/")
         machine.succeed("iptables -D nixos-fw -i etcd-test -s 192.0.2.4 -d 192.0.2.1 -p tcp --dport 2380 -j nixos-fw-accept")
         machine.fail("ip netns exec etcd-peer curl --http1.1 --noproxy '*' --interface 192.0.2.2 --connect-timeout 5 --max-time 10 --cacert /run/etcd-test/cert.pem https://192.0.2.1:2380/")
       '';
    };
  etcd-learner-migration =
    let
      pkgs = nixpkgs.legacyPackages.${system};
    in
    pkgs.testers.runNixOSTest {
      name = "etcd-learner-migration";
      nodes.machine = { pkgs, ... }: {
        environment.systemPackages = with pkgs; [ etcd openssl ];
      };
      testScript = ''
        machine.start()
        machine.succeed("bash ${../etcd-learner-migration.sh}", timeout=900)
      '';
    };
}
