let
  stable = import ./nixpkgs.nix;
  pkgs = (import stable {
    overlays = [ ];
  }); # first, load the nixpkgs with system-wide overlays
  shell = pkgs.stdenv.mkDerivation {
    name = "shell";
    buildInputs
      = with pkgs;
        [ python3 wget curl
          wireguard-tools
        ]
      ;
  };

in shell
