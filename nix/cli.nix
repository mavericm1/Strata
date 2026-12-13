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
  # app-settings.json, shell-prefs.json, runtime/, .updates/, ...).
  # Pointing STRATA_COMPONENTS_DIR at the store therefore breaks writes.
  # Instead the wrappers seed a writable components folder with
  # `cp -a --reflink=auto` (CoW clone on btrfs/XFS, regular copy elsewhere)
  # and prune stale Nix-seeded engine versions on upgrade.
  seedComponents = pkgs.writeShellApplication {
    name = "strata-seed-components";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.gnugrep
      pkgs.util-linux
    ];
    text = ''
      src=$1
      dst=$2
      mkdir -p "$dst/engine"
      exec 9>"$dst/.seed.lock"
      flock 9

      current=""
      for comp in "$src"/engine/*/; do
        [ -d "$comp" ] || continue
        name=$(basename "$comp")
        current="$current$name"$'\n'
        target="$dst/engine/$name"
        if [ -f "$target/engine-component.json" ] \
          && cmp -s "$comp/engine-component.json" "$target/engine-component.json" \
          && [ -f "$target/strata" ]; then
          continue
        fi
        tmp="$dst/engine/.seed-$name.tmp.$$"
        rm -rf "$tmp"
        mkdir -p "$tmp"
        cp -a --reflink=auto "$comp"/. "$tmp"/
        chmod -R u+w "$tmp"
        rm -rf "$target"
        mv "$tmp" "$target"
      done

      marker="$dst/engine/.nix-seeded"
      if [ -f "$marker" ]; then
        while IFS= read -r old; do
          [ -n "$old" ] || continue
          case "$old" in
            */*|.|..) continue ;;
          esac
          if ! printf '%s' "$current" | grep -Fxq "$old"; then
            rm -rf "$dst/engine/$old"
          fi
        done < "$marker"
      fi
      printf '%s' "$current" > "$marker"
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
    cp terminal/setup.py "$dest/setup.py"
    cp terminal/requirements.txt "$dest/requirements.txt"
    cp terminal/requirements-monitor.txt "$dest/requirements-monitor.txt"
    cp terminal/bin/strata "$dest/bin/strata"
    chmod +x "$dest/bin/strata"

    for dir in strata_cli strata_control serve data integrations tools ref bench; do
      if [ -d "terminal/$dir" ]; then
        cp -r "terminal/$dir" "$dest/$dir"
      fi
    done

    if [ -d "engine/third_party/strata-gguf-py" ]; then
      mkdir -p "$dest/third_party"
      cp -r "engine/third_party/strata-gguf-py" "$dest/third_party/strata-gguf-py"
    fi

    # Both terminal/bin/strata and app/desktop's control_dir() look for
    # <root>/python/bin/python3 beside strata.py.
    ln -s "${pythonEnv}" "$dest/python"

    makeWrapper "$dest/bin/strata" "$out/bin/strata" \
      --set STRATA_PYTHON "${pythonEnv}/bin/python3" \
      --prefix LD_LIBRARY_PATH : "/run/opengl-driver/lib" \
      ${lib.optionalString (componentsDir != null) ''
        --run 'case "''${1:-}" in -h|--help|--version) ;; *) if [ -z "''${STRATA_COMPONENTS_DIR:-}" ]; then export STRATA_COMPONENTS_DIR="''${XDG_DATA_HOME:-$HOME/.local/share}/strata/components"; ${seedComponents}/bin/strata-seed-components "${componentsDir}" "$STRATA_COMPONENTS_DIR"; fi ;; esac'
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
