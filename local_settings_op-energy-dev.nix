env@
{ GIT_COMMIT_HASH ? ""
, ...
}:
args@
{ pkgs
, lib
, config
, ...
}:

let
  local_settings_development = import ./local_settings_development.nix env;
  GIT_COMMIT_HASH = REPO_LOCATION: if builtins.hasAttr "GIT_COMMIT_HASH" env
    then env.GIT_COMMIT_HASH
    else
      let
        sourceWithGit = pkgs.copyPathToStore REPO_LOCATION;
      in
      builtins.readFile ( # if git commit is empty, then try to get it from git
      pkgs.runCommand "get-rev1" {
        nativeBuildInputs = [ pkgs.git ];
      } ''
        echo "OP_ENERGY_REPO_LOCATION = ${REPO_LOCATION}"
        HASH=$(cat ${sourceWithGit}/HEAD | cut -c 1-8 | tr -d '\n' || printf 'NOT A GIT REPO')
        printf $HASH > $out
      ''
    );
  op-energy-frontend-prototype-subroute = subroute:
    lib.recursiveUpdate
    {
      locations."${subroute}" = {
        return = "301 ${subroute}/";
      };
      locations."${subroute}/" = {
        alias = "${pkgs.op-energy-frontend-prototype "${subroute}/"}/";
        index = "index.html";
        tryFiles = "$uri $uri/ ${subroute}/index.html =404";
      };
    }
    ( lib.recursiveUpdate
      (pkgs.op-energy-blockspans-service-nginx-vhost-config {config = config; } "${subroute}/" "http://127.0.0.1:8999")
      ( lib.recursiveUpdate
        (pkgs.op-energy-account-service-nginx-vhost-config {config = config; } "${subroute}/" "http://127.0.0.1:8899")
        (pkgs.op-energy-api-swagger-ui-nginx-vhost-config { config = config; } "${subroute}/" "http://127.0.0.1:8998" )
      )
    )
    ;
in
{
  imports = [
    local_settings_development # this instance is development
    # dev-instance is currently a client of the tunnel
    (import ./local_settings_wireguard_client.nix (env // {
        wireguard_serverTunnelAddress = "10.254.254.254";
        wireguard_clientTunnelAddress = "10.254.254.1";
      })
    )
  ];
  networking.firewall.extraCommands = ''
    iptables -L nixos-fw || {
      iptables -N nixos-fw
    }
    iptables -C nixos-fw -i wg0 -d 127.0.0.1 -p tcp --dport 8231 -j ACCEPT || {
      iptables -I nixos-fw 3 -i wg0 -d 127.0.0.1 -p tcp --dport 8231 -j ACCEPT
    }
    '';
  networking.nat.enable = true;
  networking.nat.extraCommands = ''
    iptables -t nat -C nixos-nat-pre -i wg0 -d 10.254.254.1 -p tcp --dport 8231 -j DNAT --to-destination 127.0.0.1:8231 || {
      iptables -t nat -A nixos-nat-pre -i wg0 -d 10.254.254.1 -p tcp --dport 8231 -j DNAT --to-destination 127.0.0.1:8231 # from prod instance
    }
  '';
  boot.kernel.sysctl = { "net.ipv4.conf.all.route_localnet" = 1; };

  security.acme = {
    acceptTerms = true;
    defaults.email = "ice.redmine+oe+acme@gmail.com";
    certs = {
      "dev-exchange.op.energy" = {
        webroot = "/var/lib/acme/acme-challenge/";
        email = "ice.redmine+oe+acme@gmail.com";
        # Ensure that the web server you use can read the generated certs
        # Take a look at the group option for the web server you choose.
        group = "nginx";
        # Since we have a wildcard vhost to handle port 80,
        # we can generate certs for anything!
        # Just make sure your DNS resolves them.
        extraDomainNames = [ "dev-exchange.op-energy.info" ];
      };
    };
  };

  services.nginx = {
    virtualHosts = {
      op-energy = {
        serverName = "op-energy"; # TODO: decide if we need old frontend at all now?
        forceSSL = true;
        useACMEHost = "dev-exchange.op.energy";
        http2 = false; # waiting for the upstream version update
      };
      op-energy-mvp = lib.recursiveUpdate
        {
          serverName = "dev-exchange.op.energy";
          forceSSL = true;
          useACMEHost = "dev-exchange.op.energy";
          http2 = false; # waiting for the upstream version update
        }
        ( lib.recursiveUpdate
          (op-energy-frontend-prototype-subroute "/prototype")
          ( lib.recursiveUpdate
            (pkgs.op-energy-api-swagger-ui-nginx-vhost-config { config = config; } "/" "http://127.0.0.1:8998")
            (pkgs.op-energy-offer-service-nginx-vhost-config { config = config; } "/" "http://127.0.0.1:8909")
          )
        );
    };
  };

  # TODO: replace with something more reliable
  systemd.services = {
    ssh_tunnel = { # we use ssh tunnel to production instance in order to reuse connection to mainnet node. This service's goal is just to keep ssh tunnel alive all the time
      wantedBy = [ "multi-user.target" ];
      before = [ "op-energy-backend-mainnet.service" ];
      after = [
        "network-online.target"
      ];
      requires = [
        "network-online.target"
      ];
      serviceConfig = {
        Type = "simple";
        Restart = "always"; # we want to keep service always running
        RestartSec = "10s";
      };
      path = with pkgs; [
        openssh
      ];
      script = ''
        ssh proxy@exchange.op-energy.info -L8332:127.0.0.1:8332 -oServerAliveInterval=60 -n "while true; do sleep 10s; done"
      '';
    };
  };

  # Open ports in the firewall.
  networking.firewall.allowedTCPPorts = [
    443 # ssl backed service
  ];
  users.users = {
    nginx.extraGroups = [ "acme" ];
    erik = {
      extraGroups = [ "wheel" ];
    };
    naimish = {
      extraGroups = [ "wheel" ];
    };
    andrea.extraGroups = [ "wheel" ];
  };
  system.stateVersion = "22.05";
}
