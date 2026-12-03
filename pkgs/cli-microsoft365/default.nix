{
  lib,
  buildNpmPackage,
  fetchurl,
  stdenv,
  pkg-config,
  libsecret,
}:
buildNpmPackage (finalAttrs: {
  pname = "cli-microsoft365";
  version = "12.1.0";

  src = fetchurl {
    url = "https://registry.npmjs.org/@pnp/cli-microsoft365/-/cli-microsoft365-${finalAttrs.version}.tgz";
    hash = "sha256-6JybKJ14mwCVL+8kLCUxWhe8i5vh0qLSodoXoMOGHhw=";
  };
  sourceRoot = "package";

  # Use the release's shrinkwrap with missing registry URLs and integrity
  # hashes filled in, without changing its dependency versions.
  postPatch = ''
    install -m 0644 ${./package-lock.json} package-lock.json
    rm npm-shrinkwrap.json
  '';

  npmDepsHash = "sha256-msFABpRNp83GgS5b4kpWwuba7w5zpcdU2LEZhIGvtX8=";
  npmConfigProduction = true;
  npmFlags = ["--omit=dev"];
  nativeBuildInputs = lib.optionals stdenv.hostPlatform.isLinux [pkg-config];
  buildInputs = lib.optionals stdenv.hostPlatform.isLinux [libsecret];
  dontNpmBuild = true;

  meta = {
    description = "CLI for Microsoft 365, including SharePoint and Viva Engage";
    homepage = "https://pnp.github.io/cli-microsoft365/";
    changelog = "https://github.com/pnp/cli-microsoft365/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "m365";
    platforms = lib.platforms.unix;
  };
})
