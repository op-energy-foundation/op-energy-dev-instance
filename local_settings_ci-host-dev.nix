env@{
  production_hostname
, ...
}:
args@{ pkgs, lib, ...}:

let
  env1 = lib.recursiveUpdate env
    { wireguard_serverTunnelAddress = "10.77.0.1";
      wireguard_clientTunnelAddress = "10.77.0.2";
    };
  local_settings_development = import ./local_settings_development.nix env1;
in
{
  imports = [
    local_settings_development # this node is development
    (import ./local_settings_wireguard_client.nix (env1 // { wireguard_server = production_hostname; } ))
  ];

  services.nginx.virtualHosts.op-energy-mvp.serverName = "localhost";

  system.stateVersion = "22.05";

}
