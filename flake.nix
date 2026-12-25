{
  description = "Lean Nix package and NixOS module for Hermes Agent, built on upstream's own packaging";

  inputs = {
    hermes-agent.url = "github:NousResearch/hermes-agent/v1.1.1";
    hermes-official-plugins = {
      url = "github:NousResearch/hermes-official-plugins/104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060";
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
      pluginLib = import ./plugins.nix { inherit lib hermes-official-plugins; };
      inherit (pluginLib) mkPlugin mkOfficialPlugin mkPlugins;
      systems = builtins.attrNames hermes-agent.packages;
      forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      lib = {
        inherit
          mkHermesAgent
          mkPlugin
          mkOfficialPlugin
          mkPlugins
          ;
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
        upstreamModule = hermes-agent.nixosModules.default;
        inherit mkHermesAgent mkPlugins;
      };
      nixosModules.hermes-agent = self.nixosModules.default;

      homeManagerModules.default = import ./module.nix {
        upstreamModule = hermes-agent.homeManagerModules.default;
        inherit mkHermesAgent mkPlugins;
      };
      homeManagerModules.hermes-agent = self.homeManagerModules.default;

      checks = forAllSystems (
        pkgs:
        import ./checks.nix {
          inherit
            pkgs
            release
            mkHermesAgent
            mkPlugin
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
