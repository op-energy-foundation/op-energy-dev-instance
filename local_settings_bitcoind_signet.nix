args@{ pkgs, lib, config, ...}:

let
  # each entry: IPv4 address or CIDR, e.g. "10.254.254.254/32" -> one rpcallowip= line
  to_rpcallow = acc: client: acc + "rpcallowip=${client}\n";
  cfg = config.services.bitcoind_signet;
  allowed_clients = lib.foldl' to_rpcallow "" cfg.rpcallowip;
in
{
  options.services.bitcoind_signet = {
    enable = lib.mkEnableOption "bitcoind signet instance service";
    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      example = "127.0.0.1";
      description = "address of the host running the actual bitcoind rpc";
    };
    btc_rpc_pskhmac = lib.mkOption {
      type = lib.types.str;
      example = "hmac";
      description = "bitcoind rpc user password";
    };
    btc_user_name = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "op-energy";
      description = "bitcoind rpc user name (rpc.users entry key)";
    };
    rpcallowip = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "10.254.254.254/32" ];
      description = "list of allowed rpc clients: address or cidr, one rpcallowip= line each";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.host != "";
        message = "services.bitcoind_signet.host must be set when enabled";
      }
    ];

    services.bitcoind = {
      signet = {
        enable = true;
        extraCmdlineOptions = [ "-signet" ];
        extraConfig = ''
          [signet]
          txindex = 1
          server=1
          listen=1
          discover=1
          rpcallowip=127.0.0.1/32
          ${allowed_clients}
          rpcbind=127.0.0.1
          zmqpubrawblock=tcp://127.0.0.1:28332
          zmqpubrawtx=tcp://127.0.0.1:28333
        '';
        rpc.users = {
          "${cfg.btc_user_name}" = {
            name = cfg.btc_user_name;
            passwordHMAC = cfg.btc_rpc_pskhmac;
          };
        };
      };
    };
  };
}
