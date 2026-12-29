args@{ config, pkgs, lib, ...}:

let
  cfg = config.services.bitcoind_mainnet;
  to_rpcallow = acc: client: acc + "rpcallowip=${client}\n";
  allowed_clients = lib.foldl' to_rpcallow "" cfg.rpcallowip;
  to_firewall = acc: client: acc + ''
      ${pkgs.iptables}/bin/iptables -C nixos-fw -s ${client} -p tcp --dport 8332 -j ACCEPT || {
        ${pkgs.iptables}/bin/iptables -I nixos-fw 3 -s ${client} -p tcp --dport 8332 -j ACCEPT
      }
    '';
  rpcallowfwds = lib.foldl' to_firewall "" cfg.rpcallowip;
in
{
  options.services.bitcoind_mainnet = {
    enable = lib.mkEnableOption "bitcoind mainnet instance with rpc access control";
    host = lib.mkOption {
      type = lib.types.str;
      example = "127.0.0.1";
      default = "127.0.0.1";
      description = "address of the host running the actual bitcoind rpc";
    };
    rpcallowip = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      example = [ "10.254.254.1/32" ];
      default = [];
      description = "list of allowed ip/subnet_mask";
    };
    btc_rpc_pskhmac = lib.mkOption {
      type = lib.types.str;
      example = "hmac";
      description = "bitcoind rpc user password";
    };
    btc_user_name = lib.mkOption {
      type = lib.types.str;
      example = "op-energy";
      description = "bitcoind rpc user name (rpc.users entry key)";
    };
  };

  config = lib.mkMerge [
    # own oneshot unit, not networking.firewall.extraCommands (single
    # string option; the CI node block and exposeDnat already define it
    # on the same nodes — a third plain definition would silently drop
    # one). PartOf re-applies the rules when firewall.service restarts.
    # Defined only with subnets.
    (lib.mkIf (cfg.rpcallowip != []) {
      systemd.services.bitcoind-mainnet-firewall = {
        description = "bitcoind mainnet rpcallowip exposure rules (source-scoped ACCEPT)";
        wantedBy = [ "multi-user.target" ];
        wants = [ "firewall.service" ];
        after = [ "firewall.service" ];
        unitConfig.PartOf = [ "firewall.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = rpcallowfwds;
      };
    })
    (lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.host != "";
        message = "services.bitcoind_mainnet.host must be set when enabled";
      }
    ];

    # bitcoind mainnet instance
    services.bitcoind = {
      mainnet = {
        enable = true;
        dataDir = "/mnt/bitcoind-mainnet";
        extraConfig = ''
          txindex = 1
          server=1
          listen=1
          discover=1
          rpcallowip=127.0.0.1/32
          ${allowed_clients}
          rpcbind=0.0.0.0
        '';
        rpc.users = {
          "${cfg.btc_user_name}" = {
            name = cfg.btc_user_name;
            passwordHMAC = cfg.btc_rpc_pskhmac;
          };
        };
      };
    };
    })
  ];
}
