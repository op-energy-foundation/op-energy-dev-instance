{ GIT_COMMIT_HASH }:
let
  # Pin nixpkgs, see pinning tutorial for more details
  nixpkgs = fetchTarball "https://github.com/NixOS/nixpkgs/archive/8c50a710ddca43d7a530fb805ad55bde8d0141c5.tar.gz";
  pkgs = import nixpkgs {};

  # The two service classes the tunnel design distinguishes, as two
  # purpose-built responders. The op-energy services themselves are
  # deliberately NOT probed anywhere in this test: the VM has no usable
  # path to the chain network, so blockspan can never serve, and a probe
  # on its port would test the internet, not the tunnel.
  #   public  : answers "public-<host>" on 0.0.0.0:9101, firewall-opened —
  #             stands for services meant to answer on the public interface.
  #             ONLY prod runs it; every other node (dev and every client)
  #             has no listener AND no firewall rule there.
  publicPort  = 9101;
  #   private : answers "private-<host>" on 127.0.0.1:9102 on every node
  #             (prod and every client) — stands for the loopback-bound
  #             services the tunnel carries (LNbits :8231, bitcoind RPC
  #             :38332). It is reached across hosts ONLY through a working
  #             wireguard tunnel: a node's tunnel address:privatePort is
  #             kernel-DNATed to its 127.0.0.1:privatePort, the exact
  #             addressing a real consumer URL (BTC_URL / LNBITS_API_URL
  #             pointing at the peer's tunnel address) uses.
  privatePort = 9102;

  # the only two ports this test uses (there is no third: a tunnel probe
  # addresses tunnel-IP:privatePort directly, never a relay port)
  # responder body: a minimal HTTP answer naming its own class and host,
  # so a probe cannot pass against the wrong node
  responderScript = body: pkgs.writeShellScript "test-responder" ''
    printf 'HTTP/1.0 200 OK\r\n\r\n${body}\n'
  '';

  mkResponder = name: body: bind: port: {
    description = "CI tunnel test responder ${name}";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart =
        "${pkgs.socat}/bin/socat TCP-LISTEN:${toString port},bind=${bind},fork,reuseaddr"
        + " EXEC:${responderScript body}";
      Restart = "always";
      DynamicUser = true;
    };
  };

  # private responder: every node owns one — it is the tunnel's cargo
  testPrivateService = hostname: { ... }: {
    systemd.services.test-private-service =
      mkResponder "${hostname}-private" "private-${hostname}" "127.0.0.1" privatePort;
  };

  # public responder: server-role nodes only. Clients do not import this:
  # they have no services on publicPort, so they neither listen there nor
  # open it in their firewalls
  testPublicService = hostname: { ... }: {
    systemd.services.test-public-service =
      mkResponder "${hostname}-public" "public-${hostname}" "0.0.0.0" publicPort;
  };

  # test-only scaffolding, NOT a mirror of the role files: the real
  # hosts bind their daemons to 0.0.0.0 (services.lnbits.address,
  # rpcbind) and need no NAT or sysctls at all. The test responders bind
  # loopback, so to reproduce the consumer-visible addressing
  # (peer's tunnel address:privatePort answers) wireguard traffic is
  # DNATed to 127.0.0.1:privatePort, which is also why this module — and
  # only this module — sets net.ipv4.conf.all.route_localnet.
  # Imported exactly once per node: boot.kernel.sysctl has a uniq merge and
  # rejects the same key defined twice.
  exposeDnat = tunnelAddress: ports: {
    networking.nat.enable = true;
    boot.kernel.sysctl = { "net.ipv4.conf.all.route_localnet" = 1; };
    networking.nat.extraCommands = pkgs.lib.concatStrings (map (p: ''
      iptables -t nat -C nixos-nat-pre -i wg0 -d ${tunnelAddress} -p tcp --dport ${toString p} -j DNAT --to-destination 127.0.0.1:${toString p} || {
        iptables -t nat -A nixos-nat-pre -i wg0 -d ${tunnelAddress} -p tcp --dport ${toString p} -j DNAT --to-destination 127.0.0.1:${toString p} # from peer instance
      }
    '') ports);
    # the filter sees the POST-DNAT destination, hence -d 127.0.0.1 —
    # test-only shape: the role files accept SOURCE-scoped instead
    # (rpcallowip-driven rules, no -i/-d match)
    networking.firewall.extraCommands = pkgs.lib.concatStrings (map (p: ''
      iptables -C nixos-fw -i wg0 -d 127.0.0.1 -p tcp --dport ${toString p} -j ACCEPT || {
        iptables -I nixos-fw 3 -i wg0 -d 127.0.0.1 -p tcp --dport ${toString p} -j ACCEPT
      }
    '') ports);
  };

  # ci-host defined as 10.77.0.1, ci-host-dev is 10.77.0.2
  testTunnelProd = { pkgs, ... }: {
    # the testScript asserts installed rules via `iptables -C`; make the
    # binary an explicit dependency of the probed nodes instead of
    # relying on it being incidentarily on PATH
    environment.systemPackages = [ pkgs.iptables ];
    # the client3 proof asserts the firewall drop in the kernel log; with
    # logRefusedConnections enabled the iptables INPUT chain (the backend
    # at this pin) logs refused packets
    # (test-only hardening; on real hosts the default applies)
    networking.firewall.logRefusedConnections = pkgs.lib.mkForce true;
    imports = [ (exposeDnat "10.77.0.1" [ privatePort ]) ];
  };

  testTunnelDev = { lib, pkgs, ... }: {
    # iptables for the testScript's `iptables -C` assertions (explicit)
    environment.systemPackages = [ pkgs.iptables ];
    # 8231/38332: the LNbits / signet-RPC URL ports, served here by
    # responders: the development-role daemons are forced off on this
    # node and the responders own the exact ports behind the test's
    # loopback-DNAT scaffolding (real hosts bind 0.0.0.0, no DNAT).
    # The lnbits rpcallowip below is
    # the dev role's exposure mirror (CI tunnel addresses), so the
    # module's real firewall rule gets installed and asserted here.
    imports = [ (exposeDnat "10.77.0.2" [ privatePort 8231 38332 ]) ];
    services.bitcoind_signet.enable = lib.mkForce false;
    services.lnbits_instance = {
      enable = lib.mkForce false;
      # mirror of local_settings_op-energy-dev.nix: services.lnbits_instance.rpcallowip
      rpcallowip = [ "10.77.0.1/32" ];
    };
    systemd.services.test-private-8231 =
      mkResponder "dev-private-8231" "private-ci-host-dev" "127.0.0.1" 8231;
    systemd.services.test-private-38332 =
      mkResponder "dev-private-38332" "private-ci-host-dev" "127.0.0.1" 38332;
  };

  # client1 is registered on prod with a NON-matching public key: its
  # tunnel must never open. It exposes its private responder on the tunnel
  # address like every other node — the probe must fail on the dead
  # handshake, not on a missing relay
  testTunnelClient1 = { ... }: {
    imports = [ (exposeDnat "10.77.0.3" [ privatePort ]) ];
  };

  # a client that exposes its private responder to prod on the tunnel
  # address. Parameterised so client2 (correct registration, both
  # directions must work) and client4 (wrong PSK, probes must fail on the
  # dead handshake, not on a missing relay) get the identical shape.
  testTunnelClient2 = tunnelAddress: { ... }: {
    imports = [ (exposeDnat tunnelAddress [ privatePort ]) ];
  };

  # NixOS module shared between the two instances
  sharedModule = {
    # Since it's common for CI not to have $DISPLAY available, we have to explicitly tell the tests "please don't expect any screen available"
    virtualisation.graphics = false;
  };
  wireguard_server_publicKey = "6KGRhXaNF085aQLl/7Oq8uZRxWGHI+BPyDza2REhbUY=";
  wireguard_client0_publicKey = "ekAdkxUSKw2EX5LlxIWdMQd9Uk6no8tf17ajCjePS2c=";
  wireguard_client1_publicKey = "Wl68aeCyM1Jr9EnJy/3UOccUr6nyNrHdt7GkRL426wU=";
  wireguard_client2_publicKey = "OCv2lnKmFCzXvxhTEc+GH2kOCT5ket5TmRS1wCFfvS4=";
  wireguard_client4_publicKey = "LZiP61ybJ7oJVq7NNY6EnZ2cIM+2AC6ycYopJKy5OE8=";
  env = {
    bitcoind-mainnet-rpc-pskhmac = "d4fcd97f7a2fed9bac806a88ce10408f$423300a76481a1b3189ec406381fed941e655c65d58f46c344a2fb729284a1f1";
    bitcoind-signet-rpc-pskhmac = "15d9d48ce024de5bcbecabac7e5498eb$fae7629913c424511c787a12b83dba9e1491ba6b7b7b89ad7e14e638e90f5dc4";
    GIT_COMMIT_HASH              = GIT_COMMIT_HASH;
  };

  # The test lives in <repo>/test/; the deployment source is one directory up.
  # host.nix is the full service composition — the same module a real host
  # gets
  op-energy-host = env: import ../host.nix env;

  # CI-only secrets are provided as files under /etc/nixos/private/ (the
  # credentials_locations defaults of the hardened modules).
  # those values are only for CI environment and are not used anywhere else.
  # Every node carries the same dummy set: before the tunnel exists the two
  # instances must not share anything but the network.
  ciSecrets = { ... }: {
    environment.etc = {
      "nixos/private/OP_ENERGY_BLOCKSPANS_MAINNET_BTC_PASSWORD_SECRET" = {
        mode = "0400";
        text = "53d1321353b90780d1ba737730fb840588239a4abb7ad83c972770c3d2665f13";
      };
      "nixos/private/OP_ENERGY_BLOCKSPANS_MAINNET_DB_PASSWORD_SECRET" = {
        mode = "0400";
        text = "b6d265eb3e31b605045621125c1f687a1825fe533c9c438450095b00358c870b";
      };
      "nixos/private/OP_ENERGY_ACCOUNT_DB_PASSWORD_SECRET" = {
        mode = "0400";
        text = "9924f6a751ea9718a4b3b1a6d5151d8c08f603c09db3efcc630db2277e792c89";
      };
      "nixos/private/OP_ENERGY_OFFER_DB_PASSWORD_SECRET" = {
        mode = "0400";
        text = "83a458220507ef9a0e2542f0b605cde7797acde35235656c4f11e98f8896c6d9";
      };
      "nixos/private/OP_ENERGY_ACCOUNT_SECRET_SALT_SECRET" = {
        mode = "0400";
        text = "fb2025297c6b41a88797eaa1c68e49770d41cf9d96714ca8dd39008fe9f44cbd";
      };
      "nixos/private/OP_ENERGY_ACCOUNT_TOKEN_ENCRYPTION_PRIVATE_KEY_SECRET" = {
        mode = "0400";
        text = "vA1e9POQx0PWnuWHv5BGak4uYQ2BblQuqfEB0VMZ/563m+0Xw9M55KLtXyElYSwgIT8EE6JnRUtO9mfhRotgZo3vAShv0BAchHGkHGUPRzNNADqNlJ2p25EcinNIoXQs";
      };
      "nixos/private/INTERNAL_SERVICE_SHARED_SECRET" = {
        mode = "0400";
        text = "HS1l0+gV437Ha88GZ/DF4+XXMin765ABc6dP77CtDvk=";
      };
      "nixos/private/LITD_UI_PASSWORD_SECRET" = {
        mode = "0400";
        text = "0c556dfa9bb94e9352013badf6f8902168f75b8d934334e4ea94b1080a86cce1";
      };
      "nixos/private/OP_ENERGY_BLOCKSPANS_SIGNET_BTC_PASSWORD_SECRET" = {
        mode = "0400";
        text = "d24528e51954acde78036369b372e0510fd59ebe10cad913d0de100c13a03d29";
      };
      "nixos/private/OP_ENERGY_BLOCKSPANS_SIGNET_DB_PASSWORD_SECRET" = {
        mode = "0400";
        text = "1d47aa35cf9a5d38eac6b51e25e7351fa2f23436832a654555b8aa7b52252428";
      };
      "nixos/private/LITD_WALLET_UNLOCK_PASSWORD" = {
        mode = "0400";
        text = "63da99a2f21fbccae7493a715527ff151fd5569a649d99083943037f3d158d6f";
      };
      "nixos/private/LNBITS_FIRST_INSTALL_TOKEN" = {
        mode = "0400";
        text = "ee4f7ffeaf38a5f1c68ec53551ac846aaa64181b1e1cecf4cdc9ff5923d53153";
      };
      "nixos/private/OP_ENERGY_ACCOUNT_LNBITS_INVOICE_KEY" = {
        mode = "0400";
        text = "27dfe46f2117da53d932cddcefe29890";
      };
      "nixos/private/OP_ENERGY_ACCOUNT_LNBITS_ADMIN_KEY" = {
        mode = "0400";
        text = "7de38ec02094e1bd212bff9aa9567490";
      };
      "nixos/private/WIREGUARD_PSK" = {
        mode = "0400";
        text = "fJNK6rPms61m4xKHoVfnu+tn1fY55udDtaYfm62/ZJw=";
      };
      "nixos/private/WIREGUARD_SERVER_PRIVATE_KEY" = {
        mode = "0400";
        text = "SGtph8R2RCf5qdSqSq3F5Y1HIkcFvnViRFytFXn/420=";
      };
      "nixos/private/WIREGUARD_SERVER_PUBLIC_KEY" = {
        mode = "0400";
        text = wireguard_server_publicKey;
      };
      "nixos/private/WIREGUARD_CLIENT0_PRIVATE_KEY" = {
        mode = "0400";
        text = "0LOYEdC+X363yJdvyLWXyHoPZp59hKncH/ysTYVGkXA=";
      };
      "nixos/private/WIREGUARD_CLIENT0_PUBLIC_KEY" = {
        mode = "0400";
        text = wireguard_client0_publicKey;
      };
      "nixos/private/WIREGUARD_CLIENT1_PRIVATE_KEY" = {
        mode = "0400";
        text = "aF/bYXfnFUPqzkktcSMwECSWGkdYHUvmiPqRt7KZkVI=";
      };
      "nixos/private/WIREGUARD_CLIENT1_PUBLIC_KEY" = {
        mode = "0400";
        text = wireguard_client1_publicKey;
      };
      "nixos/private/WIREGUARD_CLIENT2_PRIVATE_KEY" = {
        mode = "0400";
        text = "uJIC28bg/k2wybut9uXFQy+dj83CcqTKMwCx9RY5Um4=";
      };
      "nixos/private/WIREGUARD_CLIENT2_PUBLIC_KEY" = {
        mode = "0400";
        text = wireguard_client2_publicKey;
      };
      "nixos/private/WIREGUARD_CLIENT4_PRIVATE_KEY" = {
        mode = "0400";
        text = "aD5RFB/FChBbb4wLfGPwbsIgfxnIU7zP3+eWKu/Z5mI=";
      };
      "nixos/private/WIREGUARD_CLIENT4_PUBLIC_KEY" = {
        mode = "0400";
        text = wireguard_client4_publicKey;
      };
      "nixos/private/WIREGUARD_CLIENT4_PSK_SERVER" = {
        mode = "0400";
        text = "EOKVfCT2jK4xkbvHqzYgRI6vJEq7Pkm9aPtH7eXeVC4=";
      };
      "nixos/private/WIREGUARD_CLIENT4_PSK_CLIENT" = {
        mode = "0400";
        text = "aHqzaGjA/0+uE9moTQqNh0Kd41kR+YyAtOLpatdwAAc=";
      };
    };
  };

  # One Op Energy instance. Each node's env carries two separate knobs:
  # `role` picks the composition entry host.nix imports
  # (local_settings_<role>.nix), `hostname` becomes networking.hostName.
  # So prod boots as `ci-host` and dev as `ci-host-dev` (role = their own
  # CI entries), while clients boot as `clientN` under the generic
  # `development` entry; the test framework's /etc/hosts — generated from
  # those effective host names — makes the peers reachable under them.
  # publicResponder: only prod runs the public service (the deployment runs
  # public workloads on the production host alone); every other node has no
  # listener on publicPort and no firewall rule for it.
  instance = env: publicResponder: { ... }: {
    imports = [
      sharedModule (op-energy-host env) ciSecrets
      (testPrivateService env.hostname)
    ] ++ pkgs.lib.optionals publicResponder [ (testPublicService env.hostname) ];

    networking.nameservers = [ "8.8.8.8" "8.8.4.4" ];

    users = {
      mutableUsers = false;
      users = {
        # For ease of debugging the VM as the `root` user
        root.password = "";
      };
    };
  };

  # Wireguard-free pair removed: with the public service existing on prod
  # alone, a WG-free control pair had nothing left to answer to each other;
  # the no-tunnel case is covered by client3 (knows the tunnel addressing,
  # holds no tunnel).
in pkgs.testers.nixosTest ({
  name = "ci-test-tunnel";

  nodes = {
    # One prod, one dev, four clients on a single network:
    #   prod (ci-host, 10.77.0.1) — the only node running the public
    #     responder (0.0.0.0:publicPort, "public-<host>"); every client must
    #     reach it on the public interface;
    #   dev (ci-host-dev, 10.77.0.2) — wireguard client0, correctly
    #     registered; must work in both directions exactly like client2;
    #   client1 (10.77.0.3) — registered with a NON-matching public key:
    #     the tunnel must stay closed for it (both directions) while its
    #     OUTBOUND public access to prod keeps working;
    #   client2 (10.77.0.4) — correctly registered working client, both
    #     directions;
    #   client3 — no wireguard at all, but knows the tunnel addressing
    #     (static route via prod's public IP): a firewall case, not a
    #     handshake case;
    #   client4 (10.77.0.5) — keys correct, PSK mismatched: handshake must
    #     never complete.
    # Every node listens on 127.0.0.1:privatePort ("private-<host>"); that
    # responder is reachable across hosts ONLY through a working tunnel, on
    # tunnel-IP:privatePort (kernel DNAT to loopback). Clients never learn
    # each other's or dev's tunnel addressing (star through prod).

    prod = { lib, ... }:
      let
        env1 = (env // {
                      hostname = "ci-host";
                      wireguard_clients = {
                        client0 = {
                          client_public_key = wireguard_client0_publicKey;
                          preshared_key_file = "/etc/nixos/private/WIREGUARD_PSK";
                          client_ip = "10.77.0.2";
                        };
                        client1 = {
                          # deliberately NON-matching public key: a valid
                          # 44-char key differing from client1's real one
                          # (first base64 char replaced).
                          # The tunnel must stay closed for client1 while
                          # client0 keeps working.
                          client_public_key =
                            "A" + builtins.substring 1 43 wireguard_client1_publicKey;
                          client_ip = "10.77.0.3";
                          preshared_key_file = "/etc/nixos/private/WIREGUARD_PSK";
                        };
                        client2 = {
                          client_public_key = wireguard_client2_publicKey;
                          client_ip = "10.77.0.4";
                          preshared_key_file = "/etc/nixos/private/WIREGUARD_PSK";
                        };
                        client4 = {
                          client_public_key = wireguard_client4_publicKey;
                          client_ip = "10.77.0.5";
                          preshared_key_file = "/etc/nixos/private/WIREGUARD_CLIENT4_PSK_SERVER";
                        };
                      };
                    });
      in
      {
        imports = [ (instance env1 true)
                    testTunnelProd
                  ];
        # consumer URL contract on prod: services point DIRECTLY at dev's
        # tunnel address (host option below) — no loopback DNAT anywhere.
        # Module defaults carry the URL ports (8231 / 38332) — do not set
        # port here; the whole point is that the ports are the contract.
        services.lnbits_instance = {
          enable = true;
          host = "10.77.0.2";
        };
        services.bitcoind_mainnet = {
          btc_rpc_pskhmac = env.bitcoind-mainnet-rpc-pskhmac;
          rpcallowip = [ "10.77.0.2/32" ];
        };
        networking.firewall.extraCommands = ''
          iptables -L nixos-fw || {
            iptables -N nixos-fw
          }
          iptables -C nixos-fw -p tcp --dport ${toString publicPort} -j ACCEPT || {
            iptables -I nixos-fw 3 -p tcp --dport ${toString publicPort} \
              -j ACCEPT
          }
        '';
      };

    dev = { lib, ... }:
      let
        env1 = (env // {
                      hostname = "ci-host-dev";
                      production_hostname = "ci-host";
                      wireguard_server_publicKey = wireguard_server_publicKey;
                      wireguard_client_privateKeyFile = "/etc/nixos/private/WIREGUARD_CLIENT0_PRIVATE_KEY";
                    });
      in
      {
        imports = [ (instance env1 false)
                    testTunnelDev
                  ];
        services.bitcoind_signet = {
          btc_user_name = "sop-energy";
          btc_rpc_pskhmac = env.bitcoind-signet-rpc-pskhmac;
        };
        networking.firewall.logRefusedConnections = pkgs.lib.mkForce true;
        services.bitcoind_mainnet.host = "10.77.0.1";
      };

    # second client: WG client half only, own private key (from ciSecrets)
    # and own tunnel address; connects to prod like every client does
    client1 = { ... }:
      let
        env1 = env // {
            role = "ci-host-dev";
            hostname = "client1";
            production_hostname = "ci-host";
            wireguard_server = "ci-host";
            wireguard_server_publicKey = wireguard_server_publicKey;
            wireguard_client_privateKeyFile = "/etc/nixos/private/WIREGUARD_CLIENT1_PRIVATE_KEY";
            wireguard_clientTunnelAddress = "10.77.0.3";
            wireguard_serverTunnelAddress = "10.77.0.1";
          };
      in
      {
        imports = [
          (instance env1 false)
          testTunnelClient1
        ];

        services.bitcoind_mainnet.host = "10.77.0.1";
        services.bitcoind_signet = {
          btc_user_name = "sop-energy";
          btc_rpc_pskhmac = env.bitcoind-signet-rpc-pskhmac;
        };
        users.mutableUsers = false;
        users.users.root.password = "";
      };

    # third client, correctly registered: must work exactly like dev
    # (client0) in both directions
    client2 = { ... }:
      let
        env1 = env // {
            role = "ci-host-dev";
            hostname = "client2";
            production_hostname = "ci-host";
            wireguard_server = "ci-host";
            wireguard_server_publicKey = wireguard_server_publicKey;
            wireguard_client_privateKeyFile = "/etc/nixos/private/WIREGUARD_CLIENT2_PRIVATE_KEY";
            wireguard_clientTunnelAddress = "10.77.0.4";
            wireguard_serverTunnelAddress = "10.77.0.1";
          };
      in
      {
        imports = [
          (instance env1 false)
          (testTunnelClient2 "10.77.0.4")
        ];
        services.bitcoind_mainnet.host = "10.77.0.1";
        services.bitcoind_signet = {
          btc_user_name = "sop-energy";
          btc_rpc_pskhmac = env.bitcoind-signet-rpc-pskhmac;
        };
        users.mutableUsers = false;
        users.users.root.password = "";
        networking.firewall.logRefusedConnections = pkgs.lib.mkForce true;
      };

    # an attacker that KNOWS the tunnel addressing but has no tunnel:
    # no wireguard at all, only a static route putting 10.77.0.1/32 via
    # the production host's PUBLIC interface. Reaching the service
    # exposed on the tunnel address must fail — its traffic arrives on
    # the public interface, where the firewall, not wg0, decides. The
    # public interface must keep working for it (otherwise the refusal
    # would not prove the firewall, just a broken network).
    client3 = { pkgs, ... }:
      let
        env1 = env // {
          hostname = "client3";
          # the no-tunnel node: the ci-host-dev role would import the
          # wireguard client (and require production_hostname + tunnel
          # addresses), which is exactly what client3 must not have
          role = "development";
        };
      in
      {
        imports = [
          (instance env1 false)
          ];
        services.bitcoind_mainnet.host = "10.77.0.1";
        services.bitcoind_signet = {
          btc_user_name = "sop-energy";
          btc_rpc_pskhmac = env.bitcoind-signet-rpc-pskhmac;
        };
        users.mutableUsers = false;
        users.users.root.password = "";
        systemd.services.client3-tunnel-ip-route = {
          description = "route prod's tunnel address via prod's public IP (no wireguard)";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = pkgs.writeShellScript "client3-tunnel-ip-route" ''
              # clients are isolated: client3 relates to prod alone, it never
              # learns routes to any other node's tunnel address
              prod_gateway="$(${pkgs.gawk}/bin/awk '$2=="ci-host"{print $1; exit}' /etc/hosts)"
              [ -n "$prod_gateway" ] || exit 1
              ${pkgs.iproute2}/bin/ip route replace 10.77.0.1/32 via "$prod_gateway"
            '';
          };
        };
      };

    # fourth client: wireguard is correct, keys are correct, but PSK is wrong
    # should test that no wireguard connection is actually possible with wrong PSK
    client4 = { ... }:
      let
        env1 = env // {
            hostname = "client4";
            production_hostname = "ci-host";
            role = "ci-host-dev";
            wireguard_server = "ci-host";
            wireguard_server_publicKey = wireguard_server_publicKey;
            wireguard_presharedKeyFile = "/etc/nixos/private/WIREGUARD_CLIENT4_PSK_CLIENT";
            wireguard_client_privateKeyFile = "/etc/nixos/private/WIREGUARD_CLIENT4_PRIVATE_KEY";
            wireguard_clientTunnelAddress = "10.77.0.5";
            wireguard_serverTunnelAddress = "10.77.0.1";
          };
      in
      {
        imports = [
          (instance env1 false)
          (testTunnelClient2 "10.77.0.5")
        ];
        services.bitcoind_mainnet.host = "10.77.0.1";
        services.bitcoind_signet = {
          btc_user_name = "sop-energy";
          btc_rpc_pskhmac = env.bitcoind-signet-rpc-pskhmac;
        };
        users.mutableUsers = false;
        users.users.root.password = "";
        networking.firewall.logRefusedConnections = pkgs.lib.mkForce true;
      };
  };

  # Disable linting for simpler debugging of the testScript
  skipLint = true;

  testScript = ''
    import json
    import sys

    start_all()

    CURL = "${pkgs.curl}/bin/curl"
    PUBLIC_PORT = ${toString publicPort}
    PRIVATE_PORT = ${toString privatePort}

    def expect(node, url, body):
        # retry: the first cross-tunnel packet triggers the wireguard
        # handshake, and the NAT expose only needs the firewall unit, not a
        # daemon, so a fresh connection is enough for each attempt
        node.wait_until_succeeds(
            "%s -sf -m 10 %s | grep -q -x %s" % (CURL, url, body), timeout=120
        )

    def refuse(node, url):
        node.fail("%s -sf -m 5 %s -o /dev/null" % (CURL, url))

    # only prod serves the public port; every node (prod and every client)
    # listens on the loopback private responder — wait_for_open_port runs
    # inside the node, so the 127.0.0.1 bind is what it sees
    prod.wait_for_open_port(PUBLIC_PORT)
    for node in [prod, dev, client1, client2, client3, client4]:
        node.wait_for_open_port(PRIVATE_PORT)

    # ---- public answers only from prod, and every client reaches it
    # (for the broken-tunnel clients the failure under test is the tunnel,
    # never the network, and that stays true here) ----
    expect(dev, "http://ci-host:%s/" % PUBLIC_PORT, "public-ci-host")
    expect(client1, "http://ci-host:%s/" % PUBLIC_PORT, "public-ci-host")
    expect(client2, "http://ci-host:%s/" % PUBLIC_PORT, "public-ci-host")
    expect(client4, "http://ci-host:%s/" % PUBLIC_PORT, "public-ci-host")
    # ... and no other node serves it: nothing of theirs answers on
    # publicPort (no listener, no firewall rule)
    refuse(prod, "http://ci-host-dev:%s/" % PUBLIC_PORT)
    refuse(prod, "http://client1:%s/" % PUBLIC_PORT)
    refuse(prod, "http://client2:%s/" % PUBLIC_PORT)
    refuse(prod, "http://client4:%s/" % PUBLIC_PORT)

    # ---- private never answers over any PUBLIC interface (permanent
    # security invariant: the tunnel phase and everything after keep these
    # failing, never turn them around) ----
    refuse(dev, "http://ci-host:%s/" % PRIVATE_PORT)
    refuse(client1, "http://ci-host:%s/" % PRIVATE_PORT)
    refuse(client2, "http://ci-host:%s/" % PRIVATE_PORT)
    refuse(prod, "http://ci-host-dev:%s/" % PRIVATE_PORT)
    refuse(prod, "http://client2:%s/" % PRIVATE_PORT)
    refuse(prod, "http://client4:%s/" % PRIVATE_PORT)

    # ---- private through WORKING tunnels only, directly on
    # tunnel-IP:privatePort (kernel DNAT to the loopback listener, the
    # addressing a real BTC_URL / LNBITS_API_URL consumer uses) ----
    expect(dev, "http://10.77.0.1:%s/" % PRIVATE_PORT, "private-ci-host")
    expect(prod, "http://10.77.0.2:%s/" % PRIVATE_PORT, "private-ci-host-dev")
    # ---- consumer URL contract: prod has NO local lnbits/signet daemon
    # and no loopback DNAT (the forwarder modules are gone) — services
    # consume the direct tunnel URLs above; these loopback ports must
    # stay closed on prod, proving nothing resurrected the old scheme ----
    # responders must answer LOCALLY on dev
    dev.succeed("${pkgs.curl}/bin/curl -sf -m 5 http://127.0.0.1:8231/ | grep -q -x private-ci-host-dev")
    dev.succeed("${pkgs.curl}/bin/curl -sf -m 5 http://127.0.0.1:38332/ | grep -q -x private-ci-host-dev")
    # dev's tunnel-expose must answer at the real ports from prod
    expect(prod, "http://10.77.0.2:8231/", "private-ci-host-dev")
    # lnbits_instance.rpcallowip must have installed the source-scoped
    # ACCEPT for prod's CI tunnel address on dev — the same rule the dev
    # role installs for 10.254.254.254/32 (checked via -C, duplicate-proof)
    dev.succeed("iptables -C nixos-fw -s 10.77.0.1/32 -p tcp --dport 8231 -j ACCEPT")
    expect(prod, "http://10.77.0.2:38332/", "private-ci-host-dev")
    # mainnet rpcallowip on prod must have installed the same rule shape
    # for port 8332 (the unit this asserts is what serves dev in prod)
    prod.succeed("iptables -C nixos-fw -s 10.77.0.2/32 -p tcp --dport 8332 -j ACCEPT")
    # ---- the direct URL contract; prod's own loopback is CLOSED ----
    refuse(prod, "http://127.0.0.1:8231/")
    refuse(prod, "http://127.0.0.1:38332/")
    expect(client2, "http://10.77.0.1:%s/" % PRIVATE_PORT, "private-ci-host")
    # ... and prod reaches the client's private responder over the same
    # mechanism, in the reverse direction
    expect(prod, "http://10.77.0.4:%s/" % PRIVATE_PORT, "private-client2")
    # star topology: a client only ever holds a route to PROD's tunnel
    # address — dev's is unreachable from client2
    refuse(client2, "http://10.77.0.2:%s/" % PRIVATE_PORT)

    # ---- client1: registered with a NON-matching public key. The
    # handshake never completes, so with the expose relay present on both
    # ends, every tunnel-bound probe still fails, in both directions ----
    refuse(client1, "http://10.77.0.1:%s/" % PRIVATE_PORT)
    refuse(prod, "http://10.77.0.3:%s/" % PRIVATE_PORT)

    # client3 has no wireguard and it relates to prod ALONE (client
    # isolation is part of the premise: a client never learns another
    # client's or dev's tunnel addressing). Its single tunnel-bound route
    # goes to prod's public IP. Preconditions must be strict: client3 also
    # has a DHCP default route, so ANY weaker check passes vacuously (a
    # first version of this test did exactly that and never reached prod).
    # Require the /32 route to exist AND to win the route selection ...
    gw = client3.succeed("awk '$2==\"ci-host\"{print $1; exit}' /etc/hosts").strip()
    # source address as the kernel itself selects it for prod's gateway --
    # reading "dev eth0" here would pick the 10.0.2.x management interface
    ip3 = client3.succeed(
        "ip route get %s | awk '{for(i=1;i<NF;i++) if($i==\"src\") print $(i+1)}'" % gw
    ).strip()
    client3.wait_until_succeeds(
        "ip route show 10.77.0.1/32 | grep -q 'via %s '" % gw, timeout=120)
    client3.wait_until_succeeds(
        "ip route get 10.77.0.1 | grep -q 'via %s '" % gw, timeout=10)
    # ... and that this route is the ONLY tunnel route it holds
    n_tunnel_routes = client3.succeed(
        "ip route show | grep '10.77.0.' | grep -c 'via '").strip()
    assert n_tunnel_routes == "1", (
        "client3 must route exactly one tunnel address (prod's), got: %s"
        % n_tunnel_routes)
    # ... prod is reachable and answers on the public interface, so the
    # path to prod itself is fine ...
    expect(client3, "http://ci-host:%s/" % PUBLIC_PORT, "public-ci-host")
    # ... and the private responder exposed on prod's TUNNEL address stays
    # refused: the traffic arrives on prod's public interface, where the
    # firewall (input policy drop; trust lives on the interface wg0, not on
    # the address range) decides. Knowledge of the tunnel address buys
    # nothing without the key.
    refuse(client3, "http://10.77.0.1:%s/" % PRIVATE_PORT)
    # the drops must have happened AT PROD, not on the way: the firewall
    # logs every refused new TCP SYN on the kernel console. grep -c, not
    # grep -q: -q exits early, SIGPIPEs the writer, and the driver's
    # pipefail turns a MATCH into exit 141 — the pipeline must drain to
    # EOF for its exit code to mean "matched"
    prod.wait_until_succeeds(
        "journalctl -k --no-pager | grep 'refused connection' "
        "| grep -c 'SRC=%s.*DPT=%s' >/dev/null" % (ip3, PRIVATE_PORT),
        timeout=30)

    # ---- client4: keys correct, PSK mismatched. With the expose relay
    # present on both ends, the handshake never completes, so the private
    # responder stays unreachable in both directions ----
    refuse(client4, "http://10.77.0.1:%s/" % PRIVATE_PORT)
    refuse(prod, "http://10.77.0.5:%s/" % PRIVATE_PORT)
  '';
})
