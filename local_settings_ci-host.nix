env:
args@{ pkgs, lib, ...}:

let
  local_settings_production = import ./local_settings_production.nix env;
  env1 = lib.recursiveUpdate env
    { wireguard_server_ip = "10.77.0.1";
    };
in
{
  imports = [
    local_settings_production # this node is production
    (import ./local_settings_wireguard_server.nix env1 )
  ];

  services.nginx.virtualHosts.op-energy-mvp.serverName = "localhost";

  system.stateVersion = "22.05";

}
