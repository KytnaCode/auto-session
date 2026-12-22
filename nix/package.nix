{
  vimUtils,
  lib,
  gnumake,
  bash,
  curl,
  fzf,
  git,
  stdenv,
  ...
}: let
  # Fetch plugins and create `.test` directory in a fixed-output derivation as there is no networking in nix's
  # checkPhase.
  testDir = stdenv.mkDerivation {
    name = "test directory";

    # Only include necessary scripts.
    src = lib.fileset.toSource {
      root = ../.;
      fileset = lib.fileset.unions [
        ../scripts/test-plugins.sh
        ../scripts/test-plugins.lock
      ];
    };

    nativeBuildInputs = [
      curl
      bash
    ];

    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = "sha256-UaRGBcQ4tPdMTBBA2KICdf0w+16UT0fRLUCH2BdS7I8=";

    # Disable unnecesary phases.
    dontConfigure = true;
    dontBuild = true;
    dontFixup = true;

    installPhase = ''
      # Needed by curl to trust remotes.
      export CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt 
        
      bash ./scripts/test-plugins.sh  

      cp -r ./.test $out
    '';
  };
in
  vimUtils.buildVimPlugin {
    pname = "auto-session";
    version = "2.5.1";

    # Include only necessary files to avoid unecessary rebuilds.
    src = lib.fileset.toSource {
      root = ../.;
      fileset = lib.fileset.unions [
        ../doc
        ../lua
        ../Makefile
        ../tests
        ../scripts
      ];
    };

    nativeCheckInputs = [
      gnumake
      bash
      fzf
      git
    ];

    # Telescope is an optional dependency, bypass neovimRequireCheck.
    nvimSkipModules = ["auto-session.pickers.telescope_actions"];

    checkPhase = ''
      runHook preCheck
          
      cp -r ${testDir} ./.test 
      chmod -R +rw ./.test 

      AUTOSESSION_NIX_BUILD=1 make test

      rm -rf ./.test ./scripts ./tests ./Makefile ./nvim.log
          
      runHook postCheck
    '';

    meta = {
      description = "Independently maintained abhi-k9 fork of rmagatti/auto-session";
      homepage = "https://github.com/abhi-k9/auto-session";
      license = lib.licenses.mit;
      platforms = import ./package-systems.nix;
    };
  }
