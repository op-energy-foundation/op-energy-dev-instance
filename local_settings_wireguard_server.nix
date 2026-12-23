# WireGuard TUNNEL SERVER side
#
# Key material (one file per line, no trailing whitespace beyond newline):
#   WIREGUARD_SERVER_PRIVATE_KEY  wg genkey on this host
# per-client
#   preshared_key_file            wg genpsk, same file on both hosts;
#                                 the preshared key is the symmetric
#                                 hedge for the post-quantum era until
#                                 the handshake itself carries a KEM
#   client_public_key             wg pubkey of the dev host key; registered
#                                 in the server's `wireguard_clients` set
#
# Clients are a set `wireguard_clients` of entries
#   { <name> = { client_public_key, preshared_key_file, client_ip }; ... }
# Every listed peer may connect; access control is exactly membership in
# this set plus the PSK. An empty set means no peers — nothing is read
# from the private directory on its behalf.
env@{
  wireguard_server_privateKeyFile ? "/etc/nixos/private/WIREGUARD_SERVER_PRIVATE_KEY"
, wireguard_clients ? {}
, wireguard_port ? 51820
, wireguard_server_ip
, ...
}:
args@{ pkgs, lib, ...}:

{
  networking.wireguard.enable = true;

  networking.wireguard.interfaces.wg0 = {
    ips = [ "${wireguard_server_ip}/24" ];
    listenPort = wireguard_port;
    privateKeyFile = wireguard_server_privateKeyFile;
    peers = lib.mapAttrsToList (clientName: client: {
      publicKey = client.client_public_key;
      presharedKeyFile = client.preshared_key_file;
      # each client tunnels only its own address; no default-route
      # capture in either direction
      allowedIPs = [ "${client.client_ip}/32" ];
      persistentKeepalive = 25;
    }) wireguard_clients;
  };

  # UDP for the handshake; traffic arriving inside the tunnel is for
  # wg0 itself
  networking.firewall.allowedUDPPorts = [ wireguard_port ];
}
