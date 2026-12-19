{
  upstreamModule,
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
  builtinPlugins = mkPlugins { inherit pkgs; };

  pluginSubmodule = lib.types.submodule (
    { name, config, ... }:
    let
      builtin = builtinPlugins.${name} or null;
    in
    {
      options = {
        enable = lib.mkEnableOption "the ${name} Hermes plugin";

        package = lib.mkOption {
          type = lib.types.nullOr lib.types.package;
          default = builtin;
          defaultText = lib.literalExpression "builtin plugin package if known, otherwise null";
          description = ''
            Directory-based plugin package (containing plugin.yaml and __init__.py)
            to symlink into the plugins directory via extraPlugins.
            May be null for bundled plugins or entry-point plugins supplied only via pythonPackages.
          '';
        };

        pluginName = lib.mkOption {
          type = lib.types.str;
          default =
            if config.package != null && config.package ? hermesPluginName then
              config.package.hermesPluginName
            else
              name;
          defaultText = lib.literalExpression "package.hermesPluginName or <attrname>";
          description = "Manifest name added to settings.plugins.enabled when this plugin is enabled.";
        };

        pythonPackages = lib.mkOption {
          type = lib.types.functionTo (lib.types.listOf lib.types.package);
          default =
            if config.package != null && config.package ? pythonPackages then
              config.package.pythonPackages
            else
              (_: [ ]);
          defaultText = lib.literalExpression "package.pythonPackages or (_: [ ])";
          description = ''
            Extra Python packages required by this plugin (evaluated against
            config.services.hermes-agent.package.python.pkgs) and merged into
            services.hermes-agent.extraPythonPackages.
          '';
        };
      };
    }
  );

  enabledPlugins = lib.filterAttrs (_: p: p.enable) cfg.plugins;
  enabledPluginList = lib.attrValues enabledPlugins;
  enabledPackages = lib.filter (p: p != null) (map (p: p.package) enabledPluginList);
  enabledNames = lib.unique (map (p: p.pluginName) enabledPluginList);
  enabledPythonPackages = lib.concatMap (
    p: p.pythonPackages cfg.package.python.pkgs
  ) enabledPluginList;
in
{
  imports = [ upstreamModule ];

  options.services.hermes-agent = {
    plugins = lib.mkOption {
      type = lib.types.attrsOf pluginSubmodule;
      default = { };
      description = ''
        Declarative, composable Hermes plugins. Multiple NixOS or Home Manager
        modules can independently enable entries under this attrset; enabled
        plugins are automatically wired into extraPlugins, extraPythonPackages,
        and settings.plugins.enabled.
      '';
      example = lib.literalExpression ''
        {
          hermes-mobile-app-connector.enable = true;
          my-plugin = {
            enable = true;
            package = nix-hermes.lib.mkPlugin {
              inherit pkgs;
              src = inputs.my-plugin;
            };
          };
        }
      '';
    };

    mobilePlugin = {
      enable = lib.mkEnableOption "the official Hermes Mobile connector plugin (alias for plugins.hermes-mobile-app-connector.enable)";

      package = lib.mkOption {
        type = lib.types.package;
        default = builtinPlugins.hermes-mobile-app-connector;
        defaultText = lib.literalExpression "nix-hermes.packages.\${pkgs.stdenv.hostPlatform.system}.hermes-mobile-app-connector";
        description = ''
          Directory-based package for the Hermes Mobile connector plugin.
          Used as the default package for plugins.hermes-mobile-app-connector when mobilePlugin.enable is true.
        '';
      };
    };
  };

  config = lib.mkMerge [
    {
      services.hermes-agent = {
        package = lib.mkDefault (mkHermesAgent {
          inherit pkgs;
        });
        settings = lib.mkBefore {
          plugins.auto_apply = false;
        };
      };
    }
    (lib.mkIf cfg.mobilePlugin.enable {
      services.hermes-agent.plugins.hermes-mobile-app-connector = {
        enable = true;
        package = lib.mkDefault cfg.mobilePlugin.package;
      };
    })
    (lib.mkIf (enabledPluginList != [ ]) {
      services.hermes-agent = {
        extraPlugins = enabledPackages;
        extraPythonPackages = enabledPythonPackages;
        settings = lib.mkBefore {
          plugins.enabled = enabledNames;
        };
      };

      assertions = map (pluginName: {
        assertion = builtins.elem pluginName (cfg.settings.plugins.enabled or [ ]);
        message = ''
          services.hermes-agent.plugins.${pluginName} is enabled, but
          services.hermes-agent.settings.plugins.enabled overrides the plugin
          list without including "${pluginName}". Prefer declaring plugins via
          services.hermes-agent.plugins, or add "${pluginName}" to
          services.hermes-agent.settings.plugins.enabled.
        '';
      }) enabledNames;
    })
  ];
}
