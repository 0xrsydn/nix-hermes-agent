{
  hermes-agent,
  mkHermesAgent,
  mkPlugins,
}:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.hermes-agent;
  plugins = mkPlugins { inherit pkgs; };
  mobilePluginName = "hermes-mobile-app-connector";
in
{
  imports = [ hermes-agent.nixosModules.default ];

  options.services.hermes-agent.mobilePlugin = {
    enable = lib.mkEnableOption "the official Hermes Mobile connector plugin (hermes-mobile-app-connector)";

    package = lib.mkOption {
      type = lib.types.package;
      default = plugins.hermes-mobile-app-connector;
      defaultText = lib.literalExpression "nix-hermes.packages.\${pkgs.stdenv.hostPlatform.system}.hermes-mobile-app-connector";
      description = ''
        Directory-based package for the Hermes Mobile connector plugin.
        Symlinked into the plugins directory via extraPlugins when enabled.
      '';
    };
  };

  config = lib.mkMerge [
    {
      services.hermes-agent.package = lib.mkDefault (mkHermesAgent {
        inherit pkgs;
      });
    }
    (lib.mkIf cfg.mobilePlugin.enable {
      services.hermes-agent.extraPlugins = [ cfg.mobilePlugin.package ];
      services.hermes-agent.settings = lib.mkBefore {
        plugins.enabled = [ mobilePluginName ];
      };

      assertions = [
        {
          assertion = builtins.elem mobilePluginName (cfg.settings.plugins.enabled or [ ]);
          message = ''
            services.hermes-agent.mobilePlugin.enable is true, but
            services.hermes-agent.settings.plugins.enabled overrides the plugin
            list without including "${mobilePluginName}". Add "${mobilePluginName}"
            to services.hermes-agent.settings.plugins.enabled.
          '';
        }
      ];
    })
  ];
}
