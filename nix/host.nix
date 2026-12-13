{
  lib,
  pkgs,
  src,
  version ? "0.2.30",
}:

pkgs.buildNpmPackage {
  pname = "strata-host";
  inherit version;
  src = "${src}/app/host";

  nodejs = pkgs.nodejs_24;
  npmDepsHash = "sha256-A99DJUth3zcQJwnWZnK35lWP/tEIi7CgSZ0kxQZ95mg=";

  # Skip Playwright browser downloads during npm ci.
  PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = "1";

  npmBuildScript = "build";

  installPhase = ''
    runHook preInstall

    dest="$out/share/strata-host"
    mkdir -p "$dest"
    cp -r dist server package.json "$dest/"

    runHook postInstall
  '';

  meta = {
    description = "Strata web UI and Node host";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
