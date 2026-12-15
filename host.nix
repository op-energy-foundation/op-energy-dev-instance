env@{
  GIT_COMMIT_HASH ? ""
, OP_ENERGY_REPO_LOCATION ? /etc/nixos/.git/modules/overlays/op-energy-blockspan-service
, OP_ENERGY_FRONTEND_REPO_LOCATION ? /etc/nixos/.git/modules/overlays/op-energy-frontend
, OP_ENERGY_FRONTEND_PROTOTYPE_REPO_LOCATION ? /etc/nixos/.git/modules/overlays/op-energy-prototype
, OP_ENERGY_FRONTEND_MVP_REPO_LOCATION ? /etc/nixos/.git/modules/overlays/op-energy-mvp
, OP_ENERGY_ACCOUNT_REPO_LOCATION ? /etc/nixos/.git/modules/overlays/op-energy
, OP_ENERGY_API_SWAGGER_UI_REPO_LOCATION ? /etc/nixos/.git/modules/overlays/op-energy-api-swagger-ui
, OP_ENERGY_LN_REPO_LOCATION ? /etc/nixos/.git/modules/overlays/op-energy-ln
  # import psk from out-of-git file
, bitcoind-signet-rpc-pskhmac ? builtins.readFile ( "/etc/nixos/private/bitcoind-signet-rpc-pskhmac.txt")
, ...
}:
args@{ pkgs, lib, config, ...}:

let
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
  opEnergyFrontendModule = import ./overlays/op-energy-frontend/frontend/module-frontend.nix { GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_FRONTEND_REPO_LOCATION; };
  opEnergyFrontendPrototypeModule = import ./overlays/op-energy-prototype/module-frontend.nix { GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_FRONTEND_PROTOTYPE_REPO_LOCATION; };
  opEnergyFrontendMVPModule = import ./overlays/op-energy-mvp/module-frontend.nix {
    GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_FRONTEND_MVP_REPO_LOCATION;
    TELEGRAM_INVITE_URL = telegramInviteURL;
    TELEGRAM_BOT_NAME = telegramBotName;
  };
  opEnergyBackendModule = import ./overlays/op-energy-blockspan-service/op-energy-backend/module-backend.nix { GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_REPO_LOCATION; };
  opEnergyAccountServiceModule = import ./overlays/op-energy/oe-account-service/op-energy-account-service/module-backend.nix { GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_ACCOUNT_REPO_LOCATION; };
  opEnergyOfferServiceModule = import ./overlays/op-energy/oe-offer-service/op-energy-offer-service/module-backend.nix { GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_ACCOUNT_REPO_LOCATION; };
  opEnergyApiSwaggerUIModule = import ./overlays/op-energy-api-swagger-ui/module-backend.nix { GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_API_SWAGGER_UI_REPO_LOCATION; };
  opEnergyLITDModule = import ./overlays/op-energy-ln/litd/module-backend.nix { GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_LN_REPO_LOCATION; };
  opEnergyLNBITSModule = import ./overlays/op-energy-ln/lnbits/module-backend.nix { GIT_COMMIT_HASH = GIT_COMMIT_HASH OP_ENERGY_LN_REPO_LOCATION; };
  # a setting, which differs between this instance and the production one,
  # read from a file outside git, as the bitcoind psk above is. host.nix is
  # the same file on every instance, so a value written here would be the
  # same everywhere -- and dev and production mirror different telegram
  # groups.
  #
  # Absent, the setting is not set at all: the offer service then follows no
  # group, and the frontend shows neither the Join Telegram nor the Connect
  # Telegram button, which is the right state for an instance, which mirrors
  # no chat.
  privateSetting = name:
    let path = "/etc/nixos/private/" + name;
    in if builtins.pathExists path
       then lib.strings.removeSuffix "\n" (builtins.readFile path)
       else "";
  telegramChatId = privateSetting "TELEGRAM_CHAT_ID";
  telegramInviteURL = privateSetting "TELEGRAM_INVITE_URL";
  telegramBotName = privateSetting "TELEGRAM_BOT_NAME";

  local_settings = import ./local_settings.nix env;
in
{
  imports = [
    local_settings
    # custom module for op-energy
    opEnergyFrontendModule
    opEnergyFrontendPrototypeModule
    opEnergyFrontendMVPModule
    opEnergyBackendModule
    opEnergyAccountServiceModule
    opEnergyOfferServiceModule
    opEnergyApiSwaggerUIModule
    opEnergyLITDModule
    opEnergyLNBITSModule
  ];
  system.stateVersion = "22.05";

  # op-energy part
  services.op-energy-backend = {
    mainnet =
      let
        db = "openergy";
      in {
      db_user = "openergy";
      db_name = db;
      credentials_locations = {
        BTC_PASSWORD_SECRET = "/etc/nixos/private/OP_ENERGY_BLOCKSPANS_MAINNET_BTC_PASSWORD_SECRET";
        DB_PASSWORD_SECRET =  "/etc/nixos/private/OP_ENERGY_BLOCKSPANS_MAINNET_DB_PASSWORD_SECRET";
      };
      extraConfig = {
        DB_PORT = 5432;
        DB_HOST = "127.0.0.1";
        API_HTTP_PORT = 8999;
        BTC_URL = "http://127.0.0.1:8332";
        BTC_USER = "op-energy";
        BTC_POLL_RATE_SECS = 10;
        PROMETHEUS_PORT = 7999;
        SCHEDULER_POLL_RATE_SECS = 10;
      };
    };
  };

  services.op-energy-account-service = {
    enable = true;
    db_name = "openergyacc";
    db_user = "openergyacc";
    credentials_locations = {
      DB_PASSWORD_SECRET =  "/etc/nixos/private/OP_ENERGY_ACCOUNT_DB_PASSWORD_SECRET";
      ACCOUNT_TOKEN_ENCRYPTION_PRIVATE_KEY_SECRET = "/etc/nixos/private/OP_ENERGY_ACCOUNT_TOKEN_ENCRYPTION_PRIVATE_KEY_SECRET";
      INTERNAL_SERVICE_SHARED_SECRET_SECRET = "/etc/nixos/private/INTERNAL_SERVICE_SHARED_SECRET";
      SECRET_SALT_SECRET =  "/etc/nixos/private/OP_ENERGY_ACCOUNT_SECRET_SALT_SECRET";
      LNBITS_INVOICE_KEY_SECRET = "/etc/nixos/private/OP_ENERGY_ACCOUNT_LNBITS_INVOICE_KEY";
      LNBITS_ADMIN_KEY_SECRET =  "/etc/nixos/private/OP_ENERGY_ACCOUNT_LNBITS_ADMIN_KEY";
    };
    extraConfig = {
      DB_PORT = 5432;
      DB_HOST = "127.0.0.1";
      API_HTTP_PORT = 8899;
      PROMETHEUS_PORT = 7899;
      LOG_LEVEL_MIN = "Debug";
      SCHEDULER_POLL_RATE_SECS = 10;
      WALLET_BACKEND = "lnbits";
      # this host's own LNbits (services.lnbits below): the account service
      # reaches it over loopback, so the API keys never leave the machine
      LNBITS_API_URL = "http://127.0.0.1:8231";
    };
  };

  services.op-energy-offer-service = {
    enable = true;
    db_name = "openergyoffer";
    db_user = "openergyoffer";
    credentials_locations = {
      DB_PASSWORD_SECRET =  "/etc/nixos/private/OP_ENERGY_OFFER_DB_PASSWORD_SECRET";
      INTERNAL_SERVICE_SHARED_SECRET_SECRET = "/etc/nixos/private/INTERNAL_SERVICE_SHARED_SECRET";
    } // lib.optionalAttrs (telegramChatId != "") {
      # the module strips the suffix to name the config key, so this is read
      # as TELEGRAM_BOT_TOKEN. Named only where there is a group to follow,
      # as systemd refuses to start a unit, whose credential file is missing
      TELEGRAM_BOT_TOKEN_SECRET = "/etc/nixos/private/TELEGRAM_BOT_TOKEN_SECRET";
    };
    extraConfig = {
      DB_PORT = 5432;
      DB_HOST = "127.0.0.1";
      API_HTTP_PORT = 8909;
      PROMETHEUS_PORT = 7909;
      LOG_LEVEL_MIN = "Debug";
      SCHEDULER_POLL_RATE_SECS = 60;
      ACCOUNT_SERVICE_API_URL = "http://127.0.0.1:8899";
    } // lib.optionalAttrs (telegramChatId != "") {
      # fromJSON rather than lib.toInt: a telegram supergroup's id is
      # negative, and toInt has not always accepted a leading minus
      TELEGRAM_CHAT_ID = builtins.fromJSON telegramChatId;
    };
  };

  services.op-energy-api-swagger-ui = {
    enable = true;
  };

  # The old Angular frontend is served on a vhost whose serverName is
  # "op-energy", a name no DNS resolves, so the bundle it builds on every
  # rebuild is unreachable: it is no longer built.
  #
  # Its module also held the only definition of nginx's shared http config
  # that was not lib.mkDefault, which is why that copy is the one nginx uses
  # today. The account and blockspan modules each carry a mkDefault copy, and
  # with this one gone those two would be merged rather than one winning,
  # giving duplicate limit_req_zone directives that nginx refuses to start on.
  # This instance therefore states that config outright, below, where it takes
  # precedence over both. The text is the account service's copy, which is the
  # complete one: it alone carries the access_log format that keeps an account
  # secret link's query string out of the log.
  services.op-energy-frontend = {
    enable = false;
  };

  services.nginx = {
    enable = true;
    appendConfig = ''
      worker_processes auto;
      worker_rlimit_nofile 100000;
    '';
    eventsConfig = ''
      worker_connections 9000;
      multi_accept on;
    '';
    serverTokens = false;
    clientMaxBodySize = "10m";
    commonHttpConfig = ''
      sendfile on;
      tcp_nopush on;
      tcp_nodelay on;

      server_name_in_redirect off;

      # reset timed out connections freeing ram
      reset_timedout_connection on;
      # maximum time between packets the client can pause when sending nginx any data
      client_body_timeout 10s;
      # maximum time the client has to send the entire header to nginx
      client_header_timeout 10s;
      # timeout which a single keep-alive client connection will stay open
      keepalive_timeout 69s;
      # maximum time between packets nginx is allowed to pause when sending the client data
      send_timeout 69s;

      # number of requests per connection, does not affect SPDY
      keepalive_requests 1337;

      # enable gzip compression
      gzip on;
      gzip_vary on;
      gzip_comp_level 6;
      gzip_min_length 1000;
      gzip_proxied expired no-cache no-store private auth;
      # text/html is always compressed by gzip module
      gzip_types application/javascript application/json application/ld+json application/manifest+json application/x-font-ttf application/x-web-app-manifest+json application/xhtml+xml application/xml font/opentype image/bmp image/svg+xml image/x-icon text/cache-manifest text/css text/plain text/vcard;

      # proxy cache
      proxy_cache off;
      proxy_cache_path /var/cache/nginx keys_zone=cache:20m levels=1:2 inactive=600s max_size=500m;

      # exempt localhost from rate limit
      geo $limited_ip {
              default         1;
              127.0.0.1       0;
      }
      map $limited_ip $limited_ip_key {
              1 $binary_remote_addr;
              0 \'\';
      }

      # rate limit requests
      limit_req_zone $limited_ip_key zone=api:5m rate=200r/m;
      limit_req_status 429;

      # rate limit connections
      limit_conn_zone $limited_ip_key zone=websocket:10m;
      limit_conn_status 429;

      # a secret link carries an account's permanent credential in its
      # query string, and the combined format nginx logs by default
      # records $request, which contains one. $uri is the path alone, so a
      # credential, which arrives in a query, is never written down.
      # Declared at the http level because log_format may not appear
      # inside a server block, and applied here so that no vhost built
      # from this config can log one by omission
      # the referer needs the same treatment as the request line. A
      # secret link's own URL is what the browser sends as the referer of
      # every request the page it opened goes on to make, and those are
      # same-origin: Referrer-Policy strict-origin-when-cross-origin
      # sends the full URL for a same-origin request, query and all. The
      # requests for the page's own bundle are made by the parser before
      # any script has run, so stripping the parameter from the address
      # bar does not come soon enough to stop it. Everything from the
      # first "?" onwards is dropped, which is categorical rather than a
      # list of parameter names to keep up to date
      map $http_referer $logged_referer {
              default        $http_referer;
              "~^([^?]*)[?]" $1;
      }

      log_format oe_no_query '$remote_addr - $remote_user [$time_local] '
                             '"$request_method $uri $server_protocol" '
                             '$status $body_bytes_sent '
                             '"$logged_referer" "$http_user_agent"';
      access_log /var/log/nginx/access.log oe_no_query;

      map $http_accept_language $header_lang {
              default en-US;
              ~*^en-US en-US;
              ~*^en en-US;
      }

      map $cookie_lang $lang {
              default $header_lang;
              ~*^en-US en-US;
              ~*^en en-US;
      }

      # catch-all so that a request to localhost:80 is not answered by
      # whichever vhost happens to be declared first. Carried over from the
      # frontend module's copy, which is the only one that had it
      server {
              listen 127.0.0.1:80;
      }
    '';
  };

  services.bitcoind = {
    signet = {
      enable = true;
      extraCmdlineOptions = [ "-signet" ];
      extraConfig = ''
        [signet]
        txindex = 1
        server=1
        listen=1
        discover=1
        rpcallowip=127.0.0.1/32
        rpcbind=127.0.0.1
        zmqpubrawblock=tcp://127.0.0.1:28332
        zmqpubrawtx=tcp://127.0.0.1:28333
      '';
      rpc.users = {
        op-energy = {
          name = "sop-energy";
          passwordHMAC = "${bitcoind-signet-rpc-pskhmac}";
        };
      };
    };
  };
  services.litd = {
    enable = true;
    network = "signet";
    uiPasswordFile = "/etc/nixos/private/LITD_UI_PASSWORD_SECRET";
    walletUnlockPasswordFile = "/etc/nixos/private/LITD_WALLET_UNLOCK_PASSWORD";
    walletUnlockAllowCreate = true;
    groupReadableCredentials = true;
    requires = [ "bitcoind-signet.service" ];
    bitcoind.rpcUser = "sop-energy";
    bitcoind.rpcPasswordFile = "/etc/nixos/private/OP_ENERGY_BLOCKSPANS_SIGNET_BTC_PASSWORD_SECRET";
  };

  services.lnbits = {
    enable = true;
    firstInstallTokenFile = "/etc/nixos/private/LNBITS_FIRST_INSTALL_TOKEN";
  };


  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    screen
    atop # process monitor
    tcpdump # traffic sniffer
    iftop # network usage monitor
    git
    config.services.litd.package
    lnd
  ];

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;

  # Open ports in the firewall.
  networking.firewall.allowedTCPPorts = [
    22
    80
    443 # ssl backed service
  ];

  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  networking.firewall.enable = true;
  networking.firewall.logRefusedConnections = false; # we are not interested in a logs of refused connections

}
