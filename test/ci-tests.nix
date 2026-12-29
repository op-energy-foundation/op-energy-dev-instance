{ GIT_COMMIT_HASH }:
let
  # Pin nixpkgs, see pinning tutorial for more details
  nixpkgs = fetchTarball "https://github.com/NixOS/nixpkgs/archive/8c50a710ddca43d7a530fb805ad55bde8d0141c5.tar.gz";
  pkgs = import nixpkgs {};

  # Single source of truth for all tests
  apiPort       = 8999;

  # NixOS module shared between server and client
  sharedModule = {
    # Since it's common for CI not to have $DISPLAY available, we have to explicitly tell the tests "please don't expect any screen available"
    virtualisation.graphics = false;
  };
  env = {
    bitcoind-mainnet-rpc-pskhmac = "d4fcd97f7a2fed9bac806a88ce10408f$423300a76481a1b3189ec406381fed941e655c65d58f46c344a2fb729284a1f1";
    bitcoind-signet-rpc-pskhmac = "15d9d48ce024de5bcbecabac7e5498eb$fae7629913c424511c787a12b83dba9e1491ba6b7b7b89ad7e14e638e90f5dc4";
    GIT_COMMIT_HASH              = GIT_COMMIT_HASH;
    hostname = "ci-host";
  };
  wireguard_server_publicKey = "U6Kb3iqes0Ub8K7HnjWDsLAlbMX5sTfkKPv68kLlHi4=";

in pkgs.testers.nixosTest ({
  name = "ci-test";

  nodes = {
    server = args@{ config, pkgs, ... }: let
      op-energy-host = import ./../host.nix env;
    in {
      imports = [
        sharedModule
        op-energy-host
      ];
      networking.firewall.allowedTCPPorts = [ 8999 ];
      networking.nameservers = [ "8.8.8.8" "8.8.4.4" ];
      services.lnbits_instance = {
        enable = true;
        host = "10.77.0.2";
      };
      services.bitcoind_mainnet = {
        rpcallowip = [ "10.77.0.2/32" ];
        btc_rpc_pskhmac = "c108b2927d0be154e82f345b6fb66eff$91f2d3dd41a746111e027fa2c56b256bb65765f98ac53c25c83d4d10403022fb";
      };

      users = {
        mutableUsers = false;
        users = {
          # For ease of debugging the VM as the `root` user
          root.password = "";
        };
      };

      # CI-only secrets are provided as files under /etc/nixos/private/ (the
      # credentials_locations defaults of the hardened modules).
      # those values are only for CI environment and are not used anywhere else
      environment.etc."nixos/private/OP_ENERGY_BLOCKSPANS_MAINNET_BTC_PASSWORD_SECRET" = {
        mode = "0400";
        text = "2150bb965ac3c23e25cbba45d9419b14ca40e3d7e538b4e0855612095ce00dab";
      };
      environment.etc."nixos/private/OP_ENERGY_BLOCKSPANS_MAINNET_DB_PASSWORD_SECRET" = {
        mode = "0400";
        text = "b6d265eb3e31b605045621125c1f687a1825fe533c9c438450095b00358c870b";
      };
      environment.etc."nixos/private/OP_ENERGY_ACCOUNT_DB_PASSWORD_SECRET" = {
        mode = "0400";
        text = "9924f6a751ea9718a4b3b1a6d5151d8c08f603c09db3efcc630db2277e792c89";
      };
      environment.etc."nixos/private/OP_ENERGY_OFFER_DB_PASSWORD_SECRET" = {
        mode = "0400";
        text = "83a458220507ef9a0e2542f0b605cde7797acde35235656c4f11e98f8896c6d9";
      };
      environment.etc."nixos/private/OP_ENERGY_ACCOUNT_SECRET_SALT_SECRET" = {
        mode = "0400";
        text = "fb2025297c6b41a88797eaa1c68e49770d41cf9d96714ca8dd39008fe9f44cbd";
      };
      environment.etc."nixos/private/OP_ENERGY_ACCOUNT_TOKEN_ENCRYPTION_PRIVATE_KEY_SECRET" = {
        mode = "0400";
        text = "vA1e9POQx0PWnuWHv5BGak4uYQ2BblQuqfEB0VMZ/563m+0Xw9M55KLtXyElYSwgIT8EE6JnRUtO9mfhRotgZo3vAShv0BAchHGkHGUPRzNNADqNlJ2p25EcinNIoXQs";
      };
      environment.etc."nixos/private/INTERNAL_SERVICE_SHARED_SECRET" = {
        mode = "0400";
        text = "HS1l0+gV437Ha88GZ/DF4+XXMin765ABc6dP77CtDvk=";
      };
      environment.etc."nixos/private/LITD_UI_PASSWORD_SECRET" = {
        mode = "0400";
        text = "0c556dfa9bb94e9352013badf6f8902168f75b8d934334e4ea94b1080a86cce1";
      };
      environment.etc."nixos/private/OP_ENERGY_BLOCKSPANS_SIGNET_BTC_PASSWORD_SECRET" = {
        mode = "0400";
        text = "d24528e51954acde78036369b372e0510fd59ebe10cad913d0de100c13a03d29";
      };
      environment.etc."nixos/private/OP_ENERGY_BLOCKSPANS_SIGNET_DB_PASSWORD_SECRET" = {
        mode = "0400";
        text = "1d47aa35cf9a5d38eac6b51e25e7351fa2f23436832a654555b8aa7b52252428";
      };
      environment.etc."nixos/private/LITD_WALLET_UNLOCK_PASSWORD" = {
        mode = "0400";
        text = "63da99a2f21fbccae7493a715527ff151fd5569a649d99083943037f3d158d6f";
      };
      environment.etc."nixos/private/LNBITS_FIRST_INSTALL_TOKEN" = {
        mode = "0400";
        text = "ee4f7ffeaf38a5f1c68ec53551ac846aaa64181b1e1cecf4cdc9ff5923d53153";
      };
      environment.etc."nixos/private/WIREGUARD_SERVER_PSK" = {
        mode = "0400";
        text = "WelOy0hXD1/1uswqJFKyk9xv/xsYPBSwgrOsCU7ADT4=";
      };
      environment.etc."nixos/private/WIREGUARD_SERVER_PUBLIC_KEY" = {
        mode = "0400";
        text = wireguard_server_publicKey;
      };
      environment.etc."nixos/private/WIREGUARD_CLIENT_PUBLIC_KEY" = {
        mode = "0400";
        text = "gQ6iv3C0c4vw9RN4AIiOGVxSrwzhWYTIhLPB8bFxKkM=";
      };

    };

    dev = args@{ config, pkgs, ... }:
      let
        env1 = env // {
            hostname = "ci-host-dev";
            production_hostname = "server";
            wireguard_server_publicKey = wireguard_server_publicKey;
            wireguard_presharedKeyFile = "/etc/nixos/private/WIREGUARD_CLIENT_PSK_CLIENT";
            wireguard_client_privateKeyFile = "/etc/nixos/private/WIREGUARD_CLIENT_PRIVATE_KEY";
            wireguard_clientTunnelAddress = "10.77.0.2";
            wireguard_serverTunnelAddress = "10.77.0.1";
          };
        op-energy-host = import ./../host.nix env1;
      in
      {
        imports = [ sharedModule
                    op-energy-host
                  ];

        environment.etc."nixos/private/WIREGUARD_CLIENT_PRIVATE_KEY" = {
          mode = "0400";
          text = "oFCNn/mBfP7jrUfvgiGe3urcRwCknYNG8e7vOR1+Nmg=";
        };
        environment.etc."nixos/private/WIREGUARD_SERVER_PSK" = {
          mode = "0400";
          text = "WelOy0hXD1/1uswqJFKyk9xv/xsYPBSwgrOsCU7ADT4=";
        };

        services.bitcoind_mainnet = {
          host = "10.77.0.1";
        };
        services.bitcoind_signet = {
          btc_user_name = "sop-energy";
          btc_rpc_pskhmac = "49258bbcfbe0a2959abbd3364407906b$a66557ff919c6ed6a12ce66dac82f6827ea2f89949d0c1013f3355aac7919938";
          rpcallowip = [ "10.77.0.1/32"];
        };
      };

    client = args@{ config, pkgs, ... }:
      {
        imports = [ sharedModule
                  ];
      };
  };

  # Disable linting for simpler debugging of the testScript
  skipLint = true;

  testScript = ''
    import json
    import sys

    start_all()

    server.wait_for_open_port(${toString apiPort })

    # just needs to succed
    raw = client.succeed(
            "${pkgs.curl}/bin/curl http://ci-host:${toString apiPort}/api/v1/oe/git-hash"
        )
    print( raw)
  '';
})
