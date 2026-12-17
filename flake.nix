{
  description = "Lean Nix package and NixOS module for Hermes Agent, built on upstream's own packaging";

  inputs = {
    hermes-agent.url = "github:NousResearch/hermes-agent/v1.0.6";
    hermes-official-plugins = {
      url = "github:NousResearch/hermes-official-plugins/b9edfe2e231aa896917703dc7c968cf51a7ac322";
      flake = false;
    };
    nixpkgs.follows = "hermes-agent/nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      hermes-agent,
      hermes-official-plugins,
    }:
    let
      inherit (nixpkgs) lib;
      release = import ./release.nix;
      mkHermesAgent = import ./package.nix { inherit lib hermes-agent release; };
      mkPlugins = import ./plugins.nix { inherit lib hermes-official-plugins; };
      systems = builtins.attrNames hermes-agent.packages;
      forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      lib = {
        inherit mkHermesAgent mkPlugins;
      };

      packages = forAllSystems (
        pkgs:
        let
          default = mkHermesAgent { inherit pkgs; };
          plugins = mkPlugins { inherit pkgs; };
        in
        {
          inherit default;
          hermes-agent = default;
          inherit (plugins) hermes-mobile-app-connector;
        }
      );

      nixosModules.default = import ./module.nix {
        inherit hermes-agent mkHermesAgent mkPlugins;
      };
      nixosModules.hermes-agent = self.nixosModules.default;

      checks = forAllSystems (
        pkgs:
        import ./checks.nix {
          inherit
            pkgs
            release
            mkHermesAgent
            mkPlugins
            nixpkgs
            ;
          nixosModule = self.nixosModules.default;
          upstreamSrc = hermes-agent;
          upstreamRev = hermes-agent.rev or "";
          officialPluginsRev = hermes-official-plugins.rev or "";
          src = ./.;
        }
      );

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
