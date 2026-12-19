{
  pkgs,
  mkHermesAgent,
  mkPlugin,
  mkPlugins,
  nixpkgs,
  nixosModule,
  release,
  upstreamSrc,
  upstreamRev,
  officialPluginsRev,
  src,
}:
let
  inherit (pkgs) lib;

  hermes = mkHermesAgent { inherit pkgs; };
  extended = hermes.override { extraDependencyGroups = [ "exa" ]; };
  plugins = mkPlugins { inherit pkgs; };
  mobilePlugin = plugins.hermes-mobile-app-connector;
  unpatchedVenv =
    (mkHermesAgent {
      inherit pkgs;
      patches = [ ];
    }).passthru.hermesVenv;

  python = pkg: "${pkg.passthru.hermesVenv}/bin/python3";

  check =
    name: script:
    pkgs.runCommand "hermes-${name}" { } ''
      set -euo pipefail
      export HOME=$(mktemp -d)
      ${script}
      touch "$out"
    '';

  evalNixos =
    modules:
    (nixpkgs.lib.nixosSystem {
      inherit (pkgs.stdenv.hostPlatform) system;
      modules = [
        nixosModule
        {
          system.stateVersion = "25.05";
          fileSystems."/" = {
            device = "nodev";
            fsType = "ext4";
          };
          boot.loader.grub.enable = false;
        }
      ]
      ++ modules;
    }).config;
in
{
  release-pin = check "release-pin" ''
    if [ ${lib.escapeShellArg upstreamRev} != ${lib.escapeShellArg release.rev} ]; then
      echo "flake.lock pins hermes-agent at ${upstreamRev}, release.nix says ${release.rev}" >&2
      exit 1
    fi
  '';

  mobile-plugin-pin = check "mobile-plugin-pin" ''
    catalog=${upstreamSrc}/plugin-catalog/hermes-mobile-app-connector.yaml
    if [ ! -f "$catalog" ]; then
      echo "missing upstream catalog file: $catalog" >&2
      exit 1
    fi
    catalog_sha=$(sed -nE 's/^sha:[[:space:]]*([0-9a-f]{40})[[:space:]]*$/\1/p' "$catalog" | head -n1)
    if [ -z "$catalog_sha" ]; then
      echo "could not parse sha from $catalog" >&2
      exit 1
    fi
    if [ ${lib.escapeShellArg officialPluginsRev} != "$catalog_sha" ]; then
      echo "flake.lock pins hermes-official-plugins at ${officialPluginsRev}, upstream catalog pins $catalog_sha" >&2
      exit 1
    fi
  '';

  cli = check "cli" ''
    for bin in hermes hermes-agent hermes-acp; do
      test -x ${hermes}/bin/$bin
    done
    ${hermes}/bin/hermes --version | tee version.txt
    grep -F ${lib.escapeShellArg release.version} version.txt
    help=$(${hermes}/bin/hermes --help)
    for command in gateway config cron skills profile plugins; do
      grep -qw "$command" <<<"$help" || { echo "missing subcommand: $command" >&2; exit 1; }
    done
    doctor=$(${hermes}/bin/hermes doctor 2>&1 || true)
    grep -q Python <<<"$doctor"
  '';

  patches-live = check "patches-live" ''
    grep -q build_kanban_stop_nudge ${hermes.passthru.hermesVenv}/lib/python*/site-packages/agent/codex_runtime.py
    if grep -rqF ${unpatchedVenv} ${hermes}; then
      echo "the package still references the unpatched venv:" >&2
      grep -rlF ${unpatchedVenv} ${hermes} >&2
      exit 1
    fi
    grep -qF ${hermes.passthru.hermesVenv} ${hermes}/bin/hermes
  '';

  provider-plugin-from-store = check "provider-plugin-from-store" ''
    export HERMES_HOME=$HOME/.hermes
    mkdir -p "$HERMES_HOME/plugins/model-providers"
    ln -s ${./tests/fixtures/store-provider} "$HERMES_HOME/plugins/model-providers/store-provider"
    ${python hermes} -c '
    import hermes_cli.main
    from hermes_cli.auth import resolve_provider
    assert resolve_provider("store-provider") == "store-provider", "a store-path provider plugin did not register"
    '
  '';

  mobile-plugin-from-store = check "mobile-plugin-from-store" ''
    test ! -e ${mobilePlugin}/tests
    test ! -e ${mobilePlugin}/pytest.ini
    test -f ${mobilePlugin}/plugin.yaml
    export HERMES_HOME=$HOME/.hermes
    mkdir -p "$HERMES_HOME/plugins"
    ln -s ${mobilePlugin} "$HERMES_HOME/plugins/nix-managed-${lib.getName mobilePlugin}"
    cat > "$HERMES_HOME/config.yaml" <<'YAML'
    plugins:
      enabled:
        - hermes-mobile-app-connector
    YAML
    ${python hermes} -c '
    import json, sys
    from pathlib import Path
    from hermes_cli.plugins import PluginManager
    from pm.nix_admission import NixPackage

    stamp = json.loads((Path(sys.argv[1]) / "share/hermes-agent/install-stamp.json").read_text())
    plugin_dir = Path(sys.argv[2])
    missing = NixPackage(tuple(stamp["pythonPath"])).missing(members=[plugin_dir])
    assert not missing, f"mobile plugin has unmet deps in Nix package: {missing}"

    pm = PluginManager()
    pm.discover_and_load()
    matches = [p for p in pm._plugins.values() if p.manifest.name == "hermes-mobile-app-connector"]
    assert len(matches) == 1, f"expected 1 mobile plugin entry, got {matches}"
    loaded = matches[0]
    assert loaded.enabled, f"mobile plugin did not enable: error={loaded.error}"
    assert loaded.error is None, f"mobile plugin failed to load: {loaded.error}"
    ' ${hermes} ${mobilePlugin}
  '';

  patched-code-loads = check "patched-code-loads" ''
    ${python hermes} -c '
    import os, sys
    import hermes_cli.main, hermes_cli.models, agent.codex_runtime, agent.model_metadata, providers.plugin_reload
    venv = os.path.realpath(sys.argv[1])
    for module in (hermes_cli.main, hermes_cli.models, agent.codex_runtime, agent.model_metadata, providers.plugin_reload):
        path = os.path.realpath(module.__file__)
        assert path.startswith(venv + "/"), f"{module.__name__} loads from {path}, outside the patched venv"
    escaped = [p for p in sys.path if os.path.isdir(os.path.join(p, "hermes_cli")) and not os.path.realpath(p).startswith(venv + "/")]
    assert not escaped, f"sys.path reaches unpatched Hermes code: {escaped}"
    assert hermes_cli.models.opencode_model_api_mode("opencode-go", "muse-ember-1.1") == "codex_responses"
    assert hermes_cli.models.opencode_model_api_mode("opencode-zen", "muse-ember-1.1") == "codex_responses"
    assert hermes_cli.models.opencode_model_api_mode("opencode-zen", "muse-wonder-1.0") == "codex_responses"
    assert agent.model_metadata.get_model_context_length("muse-ember-1.1") == 1_048_576
    ' ${hermes.passthru.hermesVenv}
  '';

  dependency-groups = check "dependency-groups" ''
    ${python hermes} -c 'import telegram, discord, slack_sdk'
    for module in faster_whisper av elevenlabs edge_tts boto3 modal daytona lark_oapi dingtalk_stream mautrix; do
      if ${python hermes} -c "import $module" 2>/dev/null; then
        echo "dropped dependency is importable: $module" >&2
        exit 1
      fi
    done
  '';

  override-keeps-layer = check "override-keeps-layer" ''
    ${python extended} -c 'import exa_py, telegram'
    grep -q build_kanban_stop_nudge ${extended.passthru.hermesVenv}/lib/python*/site-packages/agent/codex_runtime.py
    ${extended}/bin/hermes --version | grep -F ${lib.escapeShellArg release.version}
  '';

  shared-tools = check "shared-tools" ''
    grep -qF ${lib.getBin pkgs.ffmpeg-headless}/bin ${hermes}/bin/hermes
    grep -qF ${lib.getBin pkgs.git}/bin ${hermes}/bin/hermes
  '';

  lint =
    pkgs.runCommand "hermes-lint"
      {
        nativeBuildInputs = [
          pkgs.deadnix
          pkgs.nixfmt
          pkgs.statix
        ];
        src = lib.fileset.toSource {
          root = src;
          fileset = lib.fileset.fileFilter (file: file.hasExt "nix") src;
        };
      }
      ''
        cd "$src"
        find . -name '*.nix' -print0 | xargs -0 nixfmt --check
        statix check .
        deadnix --fail .
        touch "$out"
      '';

  update-scripts =
    pkgs.runCommand "hermes-update-scripts"
      {
        nativeBuildInputs = [ pkgs.python3 ];
        src = lib.fileset.toSource {
          root = src;
          fileset = lib.fileset.unions [
            (src + "/scripts")
            (src + "/tests/test_render_update_report.py")
            (src + "/tests/update-common.sh")
          ];
        };
      }
      ''
        cp -r "$src" work
        chmod -R u+w work
        cd work
        python3 -m unittest tests/test_render_update_report.py
        bash tests/update-common.sh
        touch "$out"
      '';
}
// lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
  nixos-module =
    let
      customPlugin = mkPlugin {
        inherit pkgs;
        src = ./tests/fixtures/store-provider;
        pythonPackages = ps: [ ps.packaging ];
      };
      withMobileAlias = evalNixos [
        {
          services.hermes-agent = {
            enable = true;
            mobilePlugin.enable = true;
            settings.model.default = "anthropic/claude-sonnet-4.6";
          };
        }
      ];
      withComposedPlugins = evalNixos [
        {
          services.hermes-agent = {
            enable = true;
            plugins.hermes-mobile-app-connector.enable = true;
          };
        }
        {
          services.hermes-agent.plugins.store-provider = {
            enable = true;
            package = customPlugin;
          };
        }
        {
          services.hermes-agent.plugins.chronos.enable = true;
        }
      ];
      withMissingInOverride = evalNixos [
        {
          services.hermes-agent = {
            enable = true;
            plugins.hermes-mobile-app-connector.enable = true;
            settings.plugins.enabled = [ "custom-plugin" ];
          };
        }
      ];
      withAutoApplyEnabled = evalNixos [
        {
          services.hermes-agent = {
            enable = true;
            plugins.hermes-mobile-app-connector.enable = true;
            settings.plugins.auto_apply = true;
          };
        }
      ];
      failedAssertions = cfg: map (a: a.message) (builtins.filter (a: !a.assertion) cfg.assertions);
    in
    assert customPlugin.pname == "store-provider";
    assert customPlugin.hermesPluginName == "store-provider";
    assert failedAssertions withMobileAlias == [ ];
    assert withMobileAlias.services.hermes-agent.settings.plugins.auto_apply == false;
    assert builtins.elem "hermes-mobile-app-connector"
      withMobileAlias.services.hermes-agent.settings.plugins.enabled;
    assert
      withMobileAlias.services.hermes-agent.settings.model.default == "anthropic/claude-sonnet-4.6";
    assert builtins.elem mobilePlugin withMobileAlias.services.hermes-agent.extraPlugins;
    assert failedAssertions withComposedPlugins == [ ];
    assert withComposedPlugins.services.hermes-agent.settings.plugins.auto_apply == false;
    assert builtins.elem mobilePlugin withComposedPlugins.services.hermes-agent.extraPlugins;
    assert builtins.elem customPlugin withComposedPlugins.services.hermes-agent.extraPlugins;
    assert builtins.elem "hermes-mobile-app-connector"
      withComposedPlugins.services.hermes-agent.settings.plugins.enabled;
    assert builtins.elem "store-provider"
      withComposedPlugins.services.hermes-agent.settings.plugins.enabled;
    assert builtins.elem "chronos" withComposedPlugins.services.hermes-agent.settings.plugins.enabled;
    assert builtins.length withComposedPlugins.services.hermes-agent.extraPythonPackages == 1;
    assert failedAssertions withMissingInOverride != [ ];
    assert failedAssertions withAutoApplyEnabled == [ ];
    assert withAutoApplyEnabled.services.hermes-agent.settings.plugins.auto_apply == true;
    assert builtins.elem "hermes-mobile-app-connector"
      withAutoApplyEnabled.services.hermes-agent.settings.plugins.enabled;
    check "nixos-module" ''
      echo "nixos module assertions verified"
    '';
}
