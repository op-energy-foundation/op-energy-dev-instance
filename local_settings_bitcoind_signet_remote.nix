args@{ pkgs, lib, config, ...}:

let
  cfg = config.services.bitcoind_signet;
in
{
  options.services.bitcoind_signet = {
    enable = lib.mkEnableOption "iptables DNAT of loopback bitcoind rpc url to a remote bitcoind";
    host = lib.mkOption {
      type = lib.types.str;
      example = "10.254.254.1";
      description = "address of the host running the actual bitcoind rpc";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.host != "";
        message = "services.bitcoind_signet.host must be set when enabled";
      }
    ];

  };
}
