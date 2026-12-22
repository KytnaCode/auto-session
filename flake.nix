{
  description = "abhi-k9's fork of AutoSession neovim plugin";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
  };

  outputs = {nixpkgs, ...}: let
    systems = import ./nix/package-systems.nix;
    eachSystem = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
  in {
    devShells = eachSystem (pkgs: {
      default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          gnumake
          bash
          curl
          fzf
          stylua
          pandoc
        ];
      };
    });

    packages = eachSystem (pkgs: rec {
      default = auto-session;

      auto-session = pkgs.callPackage ./nix/package.nix {};
    });
  };
}
