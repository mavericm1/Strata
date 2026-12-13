{
  lib,
  pkgs,
  src,
  strata-cli,
  strata-host,
  version ? "0.2.30",
}:

let
  componentsDir = strata-cli.componentsDir;
  seedComponents = strata-cli.seedComponents;
in
pkgs.rustPlatform.buildRustPackage {
  pname = "strata-desktop";
  inherit version;

  src = "${src}/app/desktop/src-tauri";

  cargoLock = {
    lockFile = "${src}/app/desktop/src-tauri/Cargo.lock";
  };

  nativeBuildInputs = [
    pkgs.pkg-config
    pkgs.wrapGAppsHook3
    pkgs.makeWrapper
  ];

  buildInputs = [
    pkgs.gtk3
    pkgs.webkitgtk_4_1
    pkgs.libsoup_3
    pkgs.glib
    pkgs.openssl
    pkgs.libayatana-appindicator
    pkgs.librsvg
    pkgs.cairo
    pkgs.pango
    pkgs.gdk-pixbuf
    pkgs.atk
  ];

  # tauri_build::build() validates the paths declared in tauri.conf.json's
  # bundle.resources relative to CARGO_MANIFEST_DIR. Redirect ../../host/* to
  # resources/host/* so we don't write outside the unpack directory.
  postPatch = ''
    substituteInPlace tauri.conf.json \
      --replace-fail '"../../host/' '"resources/host/'
  '';

  preBuild = ''
    mkdir -p resources/host resources/node resources/control resources/harness resources/engine-bundle
    ln -sfn "${strata-host}/share/strata-host/dist" resources/host/dist
    ln -sfn "${strata-host}/share/strata-host/server" resources/host/server
    ln -sfn "${strata-host}/share/strata-host/package.json" resources/host/package.json
  '';

  # Rust unit tests in main.rs expect a live environment / sidecar fixtures.
  doCheck = false;

  postInstall = ''
    # packaged_resource_dir() on Linux resolves <prefix>/bin/strata-desktop ->
    # <prefix>/lib/Strata/{host,node,control}.
    res="$out/lib/Strata"
    mkdir -p "$res/node" "$res/harness" "$res/engine-bundle"
    ln -s "${strata-host}/share/strata-host" "$res/host"
    ln -s "${pkgs.nodejs_24}/bin/node" "$res/node/node"
    ln -s "${strata-cli}/share/strata-terminal" "$res/control"

    install -Dm644 icons/icon.png "$out/share/icons/hicolor/512x512/apps/strata.png"
    mkdir -p "$out/share/applications"
    cat > "$out/share/applications/strata.desktop" <<'EOF'
    [Desktop Entry]
    Type=Application
    Name=Strata
    Comment=Local AI, tuned to one model.
    Exec=strata-desktop %U
    Icon=strata
    Categories=Development;Utility;
    Terminal=false
    StartupWMClass=strata-desktop
    EOF
  '';

  preFixup = ''
    gappsWrapperArgs+=(
      --prefix LD_LIBRARY_PATH : "/run/opengl-driver/lib"
      ${lib.optionalString (componentsDir != null) ''
        --run 'if [ -z "''${STRATA_COMPONENTS_DIR:-}" ]; then export STRATA_COMPONENTS_DIR="''${XDG_DATA_HOME:-$HOME/.local/share}/strata/components"; ${seedComponents}/bin/strata-seed-components "${componentsDir}" "$STRATA_COMPONENTS_DIR"; fi'
      ''}
    )
  '';

  meta = {
    description = "Strata Desktop — local AI, tuned to one model";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    mainProgram = "strata-desktop";
    platforms = lib.platforms.linux;
  };
}
