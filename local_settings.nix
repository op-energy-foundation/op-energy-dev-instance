env@{
  hostname ? import ./local_hostname.nix
, role ? hostname
, ...}:
args@{ pkgs, lib, ...}:
let
  host_local_settings = ./. + "/local_settings_${role}.nix";
  hostModule = import host_local_settings env;
in
{
  imports = [
    hostModule # import per instance local settings
  ];
  networking.hostName = lib.mkForce hostname;
}
