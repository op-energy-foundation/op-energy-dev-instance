env@{...}:
args@{ pkgs, lib, ...}:

{
  imports = [
    ./local_settings_bitcoind_signet.nix
    ./local_settings_lnbits.nix
    ./local_settings_bitcoind_mainnet_remote.nix
  ];


  services.bitcoind_mainnet = {
    enable = true;
  };
  services.bitcoind_signet = {
    enable = true;
    btc_user_name = "sop-energy";
  };
  services.lnbits_instance = {
    enable = true;
    btc_user = "sop-energy";
    requires = [ "bitcoind-signet.service" ];
  };

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    screen
    atop # process monitor
    tcpdump # traffic sniffer
    iftop # network usage monitor
    git
  ];

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;

  # Open ports in the firewall.
  networking.firewall.allowedTCPPorts = [
    22
    80
  ];


  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  networking.firewall.enable = true;
  networking.firewall.logRefusedConnections = false; # we are not interested in a logs of refused connections

}
