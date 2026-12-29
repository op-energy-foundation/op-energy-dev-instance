env@{
  bitcoind-mainnet-rpc-pskhmac ? builtins.readFile ( "/etc/nixos/private/bitcoind-mainnet-rpc-pskhmac.txt")
, ...
}:
args@{ pkgs, lib, ...}:

let
in
{
  imports = [
    # module, which enables automatic update of the configuration from git
    ./auto-apply-config.nix
    ./local_settings_bitcoind_mainnet.nix
    ./local_settings_lnbits_remote.nix
  ];
  system.stateVersion = "22.05";

  services.lnbits_instance = {
    enable = true;
  };
  services.bitcoind_mainnet = {
    enable = true;
    btc_user_name = "op-energy";
  };

}
