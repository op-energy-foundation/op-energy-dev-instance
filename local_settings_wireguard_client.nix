# WireGuard TUNNEL CLIENT side -- this node is a development host.
#
# Counterpart of local_settings_wireguard_server.nix
#
# Key material (files, see also the server header):
#   WIREGUARD_CLIENT_PRIVATE_KEY   wg genkey on this host (client1 would
#                                  use WIREGUARD_CLIENT1_PRIVATE_KEY and
#                                  pass its own file and tunnel address;
#                                  its public key must be listed in the
#                                  server's `wireguard_clients` set)
#   WIREGUARD_SERVER_PUBLIC_KEY   wg pubkey of the production host key
#   WIREGUARD_PSK                 same file as on the production host
env@{
  wireguard_server_file ? "/etc/nixos/private/WIREGUARD_SERVER"
, wireguard_client_privateKeyFile ? "/etc/nixos/private/WIREGUARD_CLIENT_PRIVATE_KEY"
, wireguard_server_publicKeyFile ? "/etc/nixos/private/WIREGUARD_SERVER_PUBLIC_KEY"
, wireguard_presharedKeyFile ? "/etc/nixos/private/WIREGUARD_PSK"
, wireguard_serverTunnelAddress
, wireguard_clientTunnelAddress
, wireguard_port ? 51820
, ...
}:
args@{ pkgs, lib, ...}:

let
  wireguard_server = if env ? "wireguard_server"
    then env.wireguard_server
    else lib.strings.removeSuffix "\n"
      (builtins.readFile wireguard_server_file);
  serverPublicKey = if env ? "wireguard_server_publicKey"
    then env.wireguard_server_publicKey
    else lib.strings.removeSuffix "\n"
      (builtins.readFile wireguard_server_publicKeyFile);

in
{
  networking.wireguard.enable = true;

  networking.wireguard.interfaces.wg0 = {
    ips = [ "${wireguard_clientTunnelAddress}/24" ];
    privateKeyFile = wireguard_client_privateKeyFile;
    peers = [
      {
        publicKey = serverPublicKey;
        presharedKeyFile = wireguard_presharedKeyFile;
        allowedIPs = [ "${wireguard_serverTunnelAddress}/32" ];
        endpoint = "${wireguard_server}:${toString wireguard_port}";
        persistentKeepalive = 25;
      }
    ];
  };
}
