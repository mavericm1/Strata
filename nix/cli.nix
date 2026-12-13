{
  lib,
  pkgs,
  src,
  version ? "0.2.30",
  python3 ? pkgs.python3,
  engines ? [ ],
  withMonitor ? true,
}:

let
  pythonEnv = python3.withPackages (
    ps:
    with ps;
    [
      numpy
      jinja2
      regex
      pyyaml
      tqdm
      requests
      pillow
      psutil
      zstandard
      truststore
    ]
    ++ lib.optionals withMonitor [
      textual
    ]
  );

  # The bundled engine component lives in the read-only Nix store, but Strata
  # treats <components>/.. as its writable per-user data folder (install/,
  # app-settings.json, runtime/, .updates/, ...). Pointing
  # STRATA_COMPONENTS_DIR at the store therefore breaks the first mkdir.
  # Instead the wrappers seed a writable components folder with hardlinks
  # (falling back to copies across filesystems) to the store components and
  # point Strata there; verify() accepts hardlinks as regular files.
  seedComponents = pkgs.writeShellApplication {
    name = "strata-seed-components";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.findutils
      pkgs.util-linux
    ];
    text = ''
      src=$1
      dst=$2
      mkdir -p "$dst/engine"
      exec 9>"$dst/.seed.lock"
      flock 9
      for comp in "$src"/engine/*/; do
        [ -d "$comp" ] || continue
        name=$(basename "$comp")
        target="$dst/engine/$name"
        if [ -f "$target/engine-component.json" ] \
          && cmp -s "$comp/engine-component.json" "$target/engine-component.json" \
          && [ -f "$target/strata" ]; then
          continue
        fi
        tmp="$dst/engine/.seed-$name.tmp.$$"
        rm -rf "$tmp"
        mkdir -p "$tmp"
        if ! cp -al "$comp"/. "$tmp"/ 2>/dev/null; then
          find "$tmp" -type d -exec chmod u+w {} +
          rm -rf "$tmp"
          mkdir -p "$tmp"
          cp -a "$comp"/. "$tmp"/
        fi
        find "$tmp" -type d -exec chmod u+w {} +
        rm -rf "$target"
        mv "$tmp" "$target"
      done
    '';
  };

  componentsDir =
    if engines == [ ] then
      null
    else if builtins.length engines == 1 then
      "${builtins.head engines}/share/strata/components"
    else
      "${
        pkgs.runCommand "strata-components" { } ''
          mkdir -p "$out/share/strata/components/engine"
          ${lib.concatMapStringsSep "\n" (eng: ''
            cp -r "${eng}/share/strata/components/engine/"* "$out/share/strata/components/engine/"
          '') engines}
        ''
      }/share/strata/components";
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "strata";
  inherit version src;

  nativeBuildInputs = [ pkgs.makeWrapper ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    dest="$out/share/strata-terminal"
    mkdir -p "$dest/bin" "$out/bin"

    cp terminal/strata.py "$dest/strata.py"
    cp terminal/requirements.txt "$dest/requirements.txt"
    cp terminal/bin/strata "$dest/bin/strata"
    chmod +x "$dest/bin/strata"

    for dir in strata_cli strata_control serve data integrations; do
      if [ -d "terminal/$dir" ]; then
        cp -r "terminal/$dir" "$dest/$dir"
      fi
    done

    # Both terminal/bin/strata and app/desktop's control_dir() look for
    # <root>/python/bin/python3 beside strata.py.
    ln -s "${pythonEnv}" "$dest/python"

    makeWrapper "$dest/bin/strata" "$out/bin/strata" \
      --set STRATA_PYTHON "${pythonEnv}/bin/python3" \
      --prefix LD_LIBRARY_PATH : "/run/opengl-driver/lib" \
      ${lib.optionalString (componentsDir != null) ''
        --run 'if [ -z "''${STRATA_COMPONENTS_DIR:-}" ]; then export STRATA_COMPONENTS_DIR="''${XDG_DATA_HOME:-$HOME/.local/share}/strata/components"; ${seedComponents}/bin/strata-seed-components "${componentsDir}" "$STRATA_COMPONENTS_DIR"; fi'
      ''}

    runHook postInstall
  '';

  passthru = {
    inherit
      pythonEnv
      engines
      componentsDir
      seedComponents
      ;
  };

  meta = {
    description = "Strata Terminal CLI and OpenAI/Anthropic-compatible local AI server";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    mainProgram = "strata";
    platforms = lib.platforms.linux;
  };
}
