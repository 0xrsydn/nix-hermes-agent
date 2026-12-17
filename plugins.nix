{
  lib,
  hermes-official-plugins,
}:
{
  pkgs,
}:
let
  mobileSrc = "${hermes-official-plugins}/hermes-mobile-app-connector";
  manifestText = builtins.readFile "${mobileSrc}/plugin.yaml";
  versionMatch = builtins.match ".*\nversion:[[:space:]]*\"([^\"]+)\".*" manifestText;
  mobileVersion =
    if versionMatch != null then
      builtins.head versionMatch
    else
      throw "could not read version from hermes-mobile-app-connector/plugin.yaml";
in
{
  hermes-mobile-app-connector = pkgs.stdenvNoCC.mkDerivation {
    pname = "hermes-mobile-app-connector";
    version = mobileVersion;

    src = lib.cleanSourceWith {
      src = mobileSrc;
      filter =
        path: _type:
        let
          base = builtins.baseNameOf path;
        in
        base != "tests" && base != "pytest.ini" && base != "__pycache__";
    };

    dontBuild = true;

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp -r . "$out/"
      runHook postInstall
    '';

    meta = {
      description = "Official Hermes Mobile connector plugin (push notifications and paired device capabilities)";
      homepage = "https://github.com/NousResearch/hermes-official-plugins/tree/main/hermes-mobile-app-connector";
      license = lib.licenses.mit;
      platforms = lib.platforms.unix;
    };
  };
}
