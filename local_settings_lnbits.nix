args@{config, lib, pkgs, ...}:

let
  cfg = config.services.lnbits_instance;
  to_client = acc: subnet: acc + ''
      ${pkgs.iptables}/bin/iptables -C nixos-fw -s ${subnet} -p tcp --dport 8231 -j ACCEPT || {
        ${pkgs.iptables}/bin/iptables -I nixos-fw 3 -s ${subnet} -p tcp --dport 8231 -j ACCEPT
      }
    '';
  rpcallowips = lib.foldl' to_client "" cfg.rpcallowip;
in
{
  options.services.lnbits_instance = {
    enable = lib.mkEnableOption "lnbits instance service";
    host = lib.mkOption {
      type = lib.types.str;
      example = "127.0.0.1";
      default = "127.0.0.1";
      description = "address of the host running the actual LNbits instance (typically the tunnel peer)";
    };
    network = lib.mkOption {
      type = lib.types.enum [ "mainnet" "testnet" "testnet4" "signet" "simnet" "regtest" ];
      default = "signet";
      example = "signet";
      description = "bitcoind instance network";
    };
    btc_user = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "sop-energy";
      description = "bitcoind rpc user name";
    };
    requires = lib.mkOption {
      default = [ ];
      type = lib.types.listOf lib.types.str;
      example = [ "bitcoind-signet.service" ];
      description = "list of services lnbits should depend on";
    };
    rpcallowip = lib.mkOption {
      default = [ ];
      type = lib.types.listOf lib.types.str;
      example = [ "1.1.1.1/32" ];
      description = "list of subnets to allow access to lnbits instance from";
    };
  };

  # the exposure rules depend on rpcallowip alone, not on cfg.enable:
  # an ACCEPT for a service that is not running is inert, and CI asserts
  # the rule shape while the daemon itself is emulated. They go into an
  # own oneshot unit, NOT networking.firewall.extraCommands: that option
  # is a single string, and on CI's prod node the node block and
  # exposeDnat already define it — had this module joined them as a third
  # plain definition, one would have been silently dropped. A unit per
  # module collides with nothing; PartOf re-applies the rules when
  # firewall.service restarts.
  config = lib.mkMerge [
    (lib.mkIf (cfg.rpcallowip != [ ]) {
      systemd.services.lnbits-instance-firewall = {
        description = "LNbits rpcallowip exposure rules (source-scoped ACCEPT)";
        wantedBy = [ "multi-user.target" ];
        wants = [ "firewall.service" ];
        after = [ "firewall.service" ];
        unitConfig.PartOf = [ "firewall.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = rpcallowips;
      };
    })
    (lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.host != "";
        message = "services.lnbits_instance.host must be set when enabled";
      }
    ];

    services.litd = {
      enable = true;
      network = cfg.network;
      uiPasswordFile = "/etc/nixos/private/LITD_UI_PASSWORD_SECRET";
      walletUnlockPasswordFile = "/etc/nixos/private/LITD_WALLET_UNLOCK_PASSWORD";
      walletUnlockAllowCreate = true;
      groupReadableCredentials = true;
      requires = cfg.requires;
      bitcoind.rpcUser = cfg.btc_user;
      bitcoind.rpcPasswordFile = "/etc/nixos/private/OP_ENERGY_BLOCKSPANS_SIGNET_BTC_PASSWORD_SECRET";
    };

    services.lnbits = {
      enable = true;
      address = "0.0.0.0";
      firstInstallTokenFile = "/etc/nixos/private/LNBITS_FIRST_INSTALL_TOKEN";
    };

    environment.systemPackages = with pkgs; [
      config.services.litd.package
      lnd
    ];
    })
  ];
}
