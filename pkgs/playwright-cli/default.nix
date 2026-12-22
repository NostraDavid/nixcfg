{
  buildNpmPackage,
  chromium,
  fetchFromGitHub,
  lib,
  makeWrapper,
}:
buildNpmPackage (finalAttrs: {
  pname = "playwright-cli";
  version = "0.1.27";
  src = fetchFromGitHub {
    owner = "microsoft";
    repo = "playwright-cli";
    tag = "v${finalAttrs.version}";
    hash = "sha256-Fmw8u25KkRBaBfHDe6O3ZXbTGQ8Gd+Y4aEz/0Z/xe9s=";
  };
  npmDepsHash = "sha256-534jscCnU71BM4rsi2A2rfrL10HJPu8Chf6QjgxFjpU=";
  npmFlags = ["--omit=dev"];
  dontNpmBuild = true;
  PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = "1";
  nativeBuildInputs = [makeWrapper];

  postInstall = ''
    wrapProgram "$out/bin/playwright-cli" \
      --set NO_UPDATE_NOTIFIER 1 \
      --set-default PLAYWRIGHT_MCP_BROWSER chromium \
      --set-default PLAYWRIGHT_MCP_EXECUTABLE_PATH ${lib.getExe chromium}
    mkdir -p "$out/share/skills"
    cp -r skills/playwright-cli "$out/share/skills/"
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/playwright-cli" --version | grep -F '${finalAttrs.version}'
    "$out/bin/playwright-cli" --help > /dev/null
    test -s "$out/share/skills/playwright-cli/SKILL.md"
    runHook postInstallCheck
  '';
  meta = {
    description = "Playwright browser automation CLI with its official agent skill";
    homepage = "https://github.com/microsoft/playwright-cli";
    license = lib.licenses.asl20;
    mainProgram = "playwright-cli";
    platforms = lib.platforms.linux;
  };
})
