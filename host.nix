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
  # read from a file outside git: host.nix is the same on every instance,
  # and dev and production mirror different telegram groups. Absent, the
  # setting is not set at all and the chat is simply off
  privateSetting = name:
    let path = "/etc/nixos/private/" + name;
    in if builtins.pathExists path
       then lib.strings.removeSuffix "\n" (builtins.readFile path)
       else "";
  telegramChatId = privateSetting "TELEGRAM_CHAT_ID";
  telegramInviteURL = privateSetting "TELEGRAM_INVITE_URL";
  telegramBotName = privateSetting "TELEGRAM_BOT_NAME";

  local_settings = import ./local_settings.nix env;

  # the raw nginx this host's vhosts and their locations inject, which is
  # where an access_log would silently take precedence over the scrubbed
  # one, for that vhost alone. It is not every way raw nginx enters the
  # config -- appendConfig, streamConfig and a whole server block written
  # into commonHttpConfig are all outside it -- only the way a vhost can
  # take itself out of the scrubbing without anything saying so
  vhostRawConfig =
    let
      vhosts = lib.attrValues config.services.nginx.virtualHosts;
    in lib.concatStringsSep "\n"
       ( map (vhost: vhost.extraConfig) vhosts
       ++ lib.concatMap
            (vhost: map (location: location.extraConfig)
                        (lib.attrValues vhost.locations))
            vhosts
       );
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
      # every account is credited this at registration, out of the wallet
      # named above like any other balance, and an account is free to
      # create. The service no longer refuses the two together -- the
      # check, which did, was dropped so a tester can trade without being
      # paid in first -- so this is the deployment saying it is content
      # for the sats to be given away. It holds while that wallet is
      # signet, where they cost nothing, and goes to 0 before it is
      # pointed at a wallet whose sats are worth something
      STARTING_BALANCE_SATS = 300000;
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
      # named only where there is a group to follow: systemd refuses to
      # start a unit whose credential file is missing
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
      # fromJSON rather than toInt: a supergroup's id is negative
      TELEGRAM_CHAT_ID = builtins.fromJSON telegramChatId;
    };
  };

  services.op-energy-api-swagger-ui = {
    enable = true;
  };

  # enable op-energy-frontend service
  services.op-energy-frontend = {
    enable = true;
  };

  # op-energy#223 added an oe_no_query log_format to the account service's
  # nginx commonHttpConfig, so that an account secret link -- which carries
  # a permanent credential -- is not written to the access log. It has
  # never reached nginx on this host.
  #
  # Three of the modules this host imports state commonHttpConfig. The
  # account and blockspan services state it with lib.mkDefault; the old
  # angular frontend states it outright, so the frontend's copy is the one
  # the module system keeps and the other two are discarded. That copy
  # predates #223 and has no oe_no_query, so nginx has been falling back to
  # its built-in combined format, which records $request in full.
  #
  # appendHttpConfig is a separate option, which the nginx module emits
  # inside the http block after the vhosts, so no commonHttpConfig
  # definition can displace what is stated here, whichever module wins.
  services.nginx.appendHttpConfig = ''
    # a secret link carries a credential in its query string, and the
    # format nginx logs by default records $request, which contains one.
    # Both maps below drop everything from the first "?" onwards, which is
    # categorical rather than a list of parameter names to keep up to date.
    #
    # $request_uri is mapped rather than $uri used directly: $uri is the
    # rewritten path, so every deep link that falls through the frontend's
    # try_files would otherwise be logged as /index.html and the access log
    # would stop saying which page was asked for.
    map $request_uri $oe_host_logged_uri {
            default        $request_uri;
            "~^([^?]*)[?]" $1;
    }

    # the referer needs the same treatment as the request line. A secret
    # link's own URL is what the browser sends as the referer of every
    # request the page it opened goes on to make, and those are same-origin,
    # which Referrer-Policy strict-origin-when-cross-origin sends in full
    map $http_referer $oe_host_logged_referer {
            default        $http_referer;
            "~^([^?]*)[?]" $1;
    }

    log_format oe_host_no_query '$remote_addr - $remote_user [$time_local] '
                           '"$request_method $oe_host_logged_uri $server_protocol" '
                           '$status $body_bytes_sent '
                           '"$oe_host_logged_referer" "$http_user_agent"';
    access_log /var/log/nginx/access.log oe_host_no_query;
  '';

  # the access log is not the only one that would carry a secret link.
  # nginx writes the request line and the referer into the error log too,
  # for a request that the api rate limit refuses and for one the account
  # service was restarting through, which are the moments a tester retries
  # a link. Its error log format is fixed at every level, so there is
  # nothing to scrub there and the level is the only lever.
  #
  # This is a reduction and not a scrub. crit drops those two, and a few
  # messages nginx still writes at crit carry a request line with them --
  # a full disk reported by pwrite(), a failed writev(), some open()
  # failures. What is left after that is bounded by how long the journal
  # keeps it, which this host does not set and this commit does not
  # change: SystemMaxUse, at a tenth of the filesystem, is all that bounds
  # it today.
  #
  # The cost is real -- connect() failed, upstream timed out, the SSL
  # handshake errors and nginx's own start and reload lines go with them,
  # and those are the fastest signal that a backend is down. error_log is
  # valid in server and location context, so a narrower version of this
  # does exist: leave the level alone here and set crit on the locations
  # that can carry a secret link. It costs more lines and leaves the
  # judgement in more places, which is the trade, not impossibility.
  services.nginx.logError = "stderr crit";

  # #223's fix was merged and then shadowed for months without anybody
  # noticing. These are what would have caught that, and what catches the
  # ways this statement of it could be undone in turn
  assertions = [
    { assertion = lib.strings.hasInfix "log_format oe_host_no_query"
                    config.services.nginx.appendHttpConfig;
      message = ''
        services.nginx.appendHttpConfig no longer defines the
        oe_host_no_query log_format, so this host would log an account
        secret link's query string. It is a credential, and a permanent
        one. Restore the scrubbing in host.nix.
      '';
    }
    # the angular frontend's commonHttpConfig is the only one stated
    # outright; the account's and the blockspan's are both lib.mkDefault,
    # so today the frontend's wins alone. Drop that module and the other
    # two are left at equal priority, where a lines option concatenates
    # them rather than picking one, and nginx is handed the whole shared
    # block twice.
    #
    # Checked with nginx -t rather than assumed: that config is refused at
    # "sendfile directive is duplicate", and every site on this host goes
    # down with it. The duplicated log_format and access_log are not what
    # breaks it -- the names here are host-local and nginx accepts two
    # access_logs on one path, writing both -- but they are the part of
    # that block this file can see, so they are what it watches for
    { assertion = !(lib.strings.hasInfix "log_format"
                      config.services.nginx.commonHttpConfig)
               && !(lib.strings.hasInfix "access_log"
                      config.services.nginx.commonHttpConfig);
      message = ''
        services.nginx.commonHttpConfig now carries a log_format or an
        access_log of its own, alongside the scrubbing stated in host.nix.
        That is op-energy#223's block reaching the http block, which only
        happens when the angular frontend's commonHttpConfig stops
        outranking the account's and the blockspan's -- and then the whole
        shared block arrives twice, which nginx refuses at "sendfile
        directive is duplicate".

        Delete #223's block from the account module, now that this host
        states the scrubbing itself, and make one module the only one
        stating commonHttpConfig.
      '';
    }
    # a vhost states its own access_log and that vhost stops using the
    # format above, for itself alone, with everything else still correct
    { assertion = !(lib.strings.hasInfix "access_log" vhostRawConfig);
      message = ''
        a vhost or a location writes its own access_log. It replaces the
        scrubbed one for that vhost, with everything else still correct and
        nothing to say so, and an account secret link goes back into a log.
        Route it through the oe_host_no_query format, or drop it.

        Note that error_log is deliberately not checked here: setting it on
        the locations that can carry a secret link, rather than host-wide,
        is the narrower version of what logError does above, and this
        assertion must not be what forbids it.
      '';
    }
    # the module builds the http block from appendHttpConfig only while
    # both of these are empty, and silently builds a different one, without
    # it, as soon as either is set
    { assertion = config.services.nginx.httpConfig == ""
               && config.services.nginx.config == "";
      message = ''
        services.nginx.httpConfig or services.nginx.config is set. The
        nginx module emits services.nginx.appendHttpConfig only while both
        are empty, so the account secret link scrubbing stated in host.nix
        would not be in the generated config at all. Move the scrubbing
        into whichever of the two now builds the http block.
      '';
    }
  ];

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
