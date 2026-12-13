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
        --set-default STRATA_COMPONENTS_DIR "${componentsDir}"
      ''}

    runHook postInstall
  '';

  passthru = {
    inherit pythonEnv engines componentsDir;
  };

  meta = {
    description = "Strata Terminal CLI and OpenAI/Anthropic-compatible local AI server";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    mainProgram = "strata";
    platforms = lib.platforms.linux;
  };
}
