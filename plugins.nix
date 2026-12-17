{
  lib,
  hermes-official-plugins,
}:
let
  parseYamlField =
    field: text:
    let
      lines = lib.splitString "\n" text;
      matchLine =
        line: builtins.match "${field}:[[:space:]]*['\"]?([^'\"#\r]+)['\"]?[[:space:]]*(#.*)?" line;
      found = lib.findFirst (line: matchLine line != null) null lines;
    in
    if found != null then lib.strings.trim (builtins.head (matchLine found)) else null;

  mkPlugin =
    {
      pkgs,
      src,
      subdir ? null,
      pname ? null,
      version ? null,
      pythonPackages ? (_: [ ]),
      meta ? { },
    }:
    let
      pluginRoot = if subdir == null then src else "${src}/${subdir}";
      manifestPath = "${pluginRoot}/plugin.yaml";
      manifestText = builtins.readFile manifestPath;
      manifestName = parseYamlField "name" manifestText;
      manifestVersion = parseYamlField "version" manifestText;
      resolvedName =
        if pname != null then
          pname
        else if manifestName != null then
          manifestName
        else
          throw "mkPlugin: could not read 'name' from ${manifestPath}";
      resolvedVersion =
        if version != null then
          version
        else if manifestVersion != null then
          manifestVersion
        else
          "0.0.0";
    in
    pkgs.stdenvNoCC.mkDerivation {
      pname = resolvedName;
      version = resolvedVersion;

      src = lib.cleanSourceWith {
        src = pluginRoot;
        filter =
          path: _type:
          let
            base = builtins.baseNameOf path;
          in
          base != "tests" && base != "pytest.ini" && base != "__pycache__" && base != ".git";
      };

      dontBuild = true;

      installPhase = ''
        runHook preInstall
        mkdir -p "$out"
        cp -r . "$out/"
        runHook postInstall
      '';

      passthru = {
        hermesPluginName = if manifestName != null then manifestName else resolvedName;
        inherit pythonPackages;
      };

      meta = {
        platforms = lib.platforms.unix;
      }
      // meta;
    };

  mkOfficialPlugin =
    {
      pkgs,
      subdir,
      pname ? null,
      version ? null,
      pythonPackages ? (_: [ ]),
      meta ? { },
    }:
    mkPlugin {
      inherit
        pkgs
        subdir
        pname
        version
        pythonPackages
        ;
      src = hermes-official-plugins;
      meta = {
        homepage = "https://github.com/NousResearch/hermes-official-plugins/tree/main/${subdir}";
        license = lib.licenses.mit;
      }
      // meta;
    };

  mkPlugins =
    { pkgs }:
    {
      hermes-mobile-app-connector = mkOfficialPlugin {
        inherit pkgs;
        subdir = "hermes-mobile-app-connector";
        meta.description = "Official Hermes Mobile connector plugin (push notifications and paired device capabilities)";
      };
    };
in
{
  inherit mkPlugin mkOfficialPlugin mkPlugins;
}
