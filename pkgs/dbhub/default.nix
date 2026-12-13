{
  fetchurl,
  lib,
  makeWrapper,
  nodejs_24,
  stdenvNoCC,
  unzip,
}: let
  pins = builtins.fromJSON (builtins.readFile ./pins.json);
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "dbhub";
    inherit (pins) version;

    # The npm distribution includes the workbench and demo omitted from MCPB.
    src = fetchurl {
      url = "https://registry.npmjs.org/@bytebase/dbhub/-/dbhub-${finalAttrs.version}.tgz";
      hash = pins.npmHash;
    };
    bundle = fetchurl {
      url = "https://github.com/bytebase/dbhub/releases/download/v${finalAttrs.version}/dbhub-${finalAttrs.version}.mcpb";
      hash = pins.bundleHash;
    };
    nativeBuildInputs = [makeWrapper unzip];
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      unzip -p "$bundle" server/index.js | cmp - dist/index.js
      mkdir -p "$out/lib/dbhub"
      cp -r dist package.json LICENSE "$out/lib/dbhub/"
      unzip -q "$bundle" 'node_modules/*' -d "$out/lib/dbhub"
      # Use ssh2's JS fallback instead of the release runner's Linux-only addons.
      rm -rf "$out/lib/dbhub/node_modules/"{cpu-features/build,ssh2/lib/protocol/crypto/build}
      makeWrapper ${nodejs_24}/bin/node "$out/bin/dbhub" \
        --add-flags "$out/lib/dbhub/dist/index.js"
      runHook postInstall
    '';
    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      test -f "$out/lib/dbhub/dist/public/index.html"
      test -d "$out/lib/dbhub/dist/demo"
      ${nodejs_24}/bin/node --input-type=module - "$out/bin/dbhub" <<'JS'
      import assert from "node:assert/strict";
      import { spawnSync } from "node:child_process";
      const messages = [
        { id: 1, method: "initialize", params: { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "nixcfg-check", version: "1" } } },
        { method: "notifications/initialized" },
        { id: 2, method: "tools/list", params: {} },
        { id: 3, method: "tools/call", params: { name: "execute_sql", arguments: { sql: "SELECT 42 AS answer" } } },
      ];
      const result = spawnSync(process.argv[2], ["--transport", "stdio", "--dsn", "sqlite:///:memory:"], {
        input: messages.map(message => JSON.stringify({ jsonrpc: "2.0", ...message })).join("\n") + "\n",
        encoding: "utf8", timeout: 15000, cwd: process.env.TMPDIR,
      });
      assert.equal(result.error, undefined);
      assert.equal(result.status, 0, result.stderr);
      const replies = result.stdout.trim().split("\n").map(line => JSON.parse(line));
      assert.equal(replies.find(reply => reply.id === 1).result.serverInfo.version, "${finalAttrs.version}");
      const tools = replies.find(reply => reply.id === 2).result.tools.map(tool => tool.name);
      assert.ok(tools.includes("execute_sql") && tools.includes("search_objects"));
      const query = replies.find(reply => reply.id === 3).result;
      assert.ok(!query.isError, JSON.stringify(query));
      assert.match(JSON.stringify(query.content), /42/);
      console.log("DBHub MCP initializes and executes SQL using an in-memory database.");
      JS
      runHook postInstallCheck
    '';

    meta = {
      description = "Database MCP server for PostgreSQL, MySQL, MariaDB, SQL Server, Oracle and SQLite";
      homepage = "https://dbhub.ai";
      license = lib.licenses.mit;
      mainProgram = "dbhub";
      platforms = ["x86_64-linux" "aarch64-darwin"];
    };
  })
