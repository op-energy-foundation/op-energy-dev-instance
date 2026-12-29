args@{ pkgs, lib, config, ...}:

let
  cfg = config.services.lnbits_instance;
in
{
  options.services.lnbits_instance = {
    enable = lib.mkEnableOption "enable remote instance declaration of lnbits";
    host = lib.mkOption {
      type = lib.types.str;
      example = "10.254.254.1";
      description = "address of the host running the actual LNbits instance (typically the tunnel peer)";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.host != "";
        message = "services.lnbits_instance.host must be set when enabled";
      }
    ];

  };
}
