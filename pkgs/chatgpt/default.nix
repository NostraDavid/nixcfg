{
  chatgpt,
  coreutils,
  libGL,
  nodejs,
  python3,
}:
chatgpt.overrideAttrs (old: {
  meta = old.meta // {platforms = ["x86_64-linux"];};
  passthru =
    old.passthru
    // {
      sources.x86_64-linux = rec {
        version = "26.1218.102019";
        src = {
          url = "https://persistent.oaistatic.com/codex-app-prod/linux/deb/pool/main/c/chatgpt/chatgpt_${version}_amd64.deb";
          hash = "sha256-G1G9SEyiwUj9e+4fECVNzpV1DcjIhT1uiqnBAHK26Qs=";
        };
      };
    };

  dontStrip = false;
  nativeBuildInputs = old.nativeBuildInputs ++ [python3];
  autoPatchelfIgnoreMissingDeps = [
    "libQt5Core.so.5"
    "libQt5Gui.so.5"
    "libQt5Widgets.so.5"
    "libc.musl-x86_64.so.1"
  ];

  # autoPatchelf moves PT_INTERP beyond detect-libc's 2 KiB scan. Its
  # process.report fallback trips Electron's CFI, so use the glibc watcher.
  # Keep the replacement length unchanged to preserve ASAR offsets.
  postPatch = ''
    grep -aFq 'const family = familySync();' usr/lib/chatgpt/resources/app.asar
    sed -i "s|const family = familySync();|const family = 'glibc'     ;|" usr/lib/chatgpt/resources/app.asar

    # Node's recursive copy preserves the Nix store's read-only mode. The
    # local Work executor must rewrite its copied MCP configuration.
    python3 - <<'PY'
    import mmap
    import re

    with open("usr/lib/chatgpt/resources/app.asar", "r+b") as file, mmap.mmap(file.fileno(), 0) as archive:
        # Nix manages the local node_repl entry. Desktop threads still receive
        # the app's own runtime config, including their browser credentials.
        config_write = re.compile(
            rb'\.\.\.\((?P<alias>[\w$]+)=(?P<config>[\w$]+),\[\{keyPath:(?P<key>`mcp_servers\.\$\{[\w$]+\.[\w$]+\}`),'
            rb'mergeStrategy:"replace",value:(?P=alias)\?\.\[(?P=key)\]\?\?null\},'
            rb'(?P<cleanup>\.\.\.[\w$]+\.map\([^{}]+\{keyPath:`shell_environment_policy\.set\.\$\{[\w$]+\}`,mergeStrategy:"replace",value:null\}\)\))\]\)'
            rb'(?P<tail>,\{keyPath:`mcp_servers\.[^;]+\];return await (?P<connection>[\w$]+)\.sendAppServerRequest\("config/batchWrite",\{edits:[\w$]+,expectedVersion:null,)'
            rb'filePath:null,'
        )
        matches = list(config_write.finditer(archive))
        assert len(matches) == 1, "desktop node_repl config write changed"
        match = matches[0]
        # The omitted filePath defaults to the same user config. Reuse the
        # key expression so the replacement fits without moving ASAR offsets.
        after = (
            b'...' + match['connection'] + b'.hostConfig.kind==="local"?[]:[{keyPath:'
            + match['alias'] + b'=' + match['key'] + b',mergeStrategy:"replace",value:'
            + match['config'] + b'?.[' + match['alias'] + b']??null}],'
            + match['cleanup'] + match['tail']
        )
        assert len(after) <= len(match[0]), "desktop config patch changes ASAR offsets"
        archive[match.start():match.end()] = after.ljust(len(match[0]))
        # Match the write itself, independent of how the initializer is exported.
        # Reuse its filesystem and path expressions without introducing bindings.
        write = re.compile(
            rb'await (?P<fs>[\w$]+(?:\(\)|\.default))\.writeFile\('
            rb'(?P<path>[\w$]+(?:\(\)|\.default)\.join\([\w$]+,["`]\.mcp\.json["`]\)),'
        )
        writes = [m for m in write.finditer(archive) if b"executorPluginRoot:" in archive[max(0, m.start()-2048):m.start()]
                  and b"codex_app:" in archive[m.end():m.end()+256]]
        assert len(writes) == 1, "executor configuration write changed"
        target = writes[0]
        start = archive.rfind(b"executorPluginRoot:", 0, target.start())
        before = archive[start:target.end()]
        # Reclaim space from Windows-only branches in this Linux package.
        platform = rb'(?:"win32"===process\.platform|process\.platform===`win32`)'
        guard = rb'(?:"win32"!==process\.platform|process\.platform!==`win32`)&&'
        after, count = re.subn(guard, b"", before)
        assert count == 1, "executor platform guard changed"
        after, count = re.subn(platform + rb'\?await [\w$]+(?:\(\)|\.default)\.realpath\(([\w$]+)\):\1\b', rb'\1', after)
        assert count == 1, "executor Windows path changed"
        chmod = b"await " + target["fs"] + b".chmod(" + target["path"] + b",384),"
        after = after[:-len(target[0])] + chmod + target[0]
        assert len(after) <= len(before), "executor permissions patch changes ASAR offsets"
        archive[start:target.end()] = after.ljust(len(before))


        # Marketplace materialization edits copied plugin metadata and removes
        # disabled skills. Node's cp preserves immutable Nix-store permissions.
        copy_patterns = (
            rb"async function(?: ([\w$]+))?\(e,t\)\{if\([\w$]+\.default\.platform===`darwin`\)\{await ([\w$]+)\(`/usr/bin/ditto`",
            rb'async function(?: ([\w$]+))?\(e,t\)\{if\("darwin"===[\w$]+\(\)\.platform\)return void await ([\w$]+)\("/usr/bin/ditto"',
            rb'async function(?: ([\w$]+))?\(e,t\)\{if\("darwin"===[\w$]+\(\)\.platform\)\{let [\w$]+=\(\)=>([\w$]+)\("/usr/bin/ditto",\["--noqtn",e,t\]\);',
        )
        helpers = [match for pattern in copy_patterns for match in re.finditer(pattern, archive)]
        assert len(helpers) == 1, "marketplace copy helper changed"
        helper = helpers[0]
        start = helper.start()
        name, runner = helper.groups()
        if name:
            end = archive.find(b"async function ", helper.end())
        else:
            end = archive.find(b"}(", helper.end())
            assert end >= 0, "marketplace copy helper call not found"
            end += 1
        assert end > start, "marketplace copy helper boundary not found"
        before = archive[start:end]
        assert re.search(rb"await [\w$]+(?:\.default|\(\))\.cp\(e,t,", before), "marketplace copy helper changed"
        after = b'async function' + (b' ' + name if name else b"") + b'(e,t){await ' + runner + b'(`${coreutils}/bin/cp`,[`-R`,`--`,e+`/.`,t]);await ' + runner + b'(`${coreutils}/bin/chmod`,[`-R`,`u+w`,`--`,t])}'
        assert len(after) <= len(before), "marketplace permissions patch changes ASAR offsets"
        archive[start:end] = after.ljust(len(before))
    PY
  '';

  # Work and the CUA wrappers use the matching bundled Node, Codex and plugins.
  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -R --no-preserve=ownership usr/. "$out/"
    runHook postInstall
  '';

  nativeInstallCheckInputs = [nodejs];
  installCheckPhase = ''
    runHook preInstallCheck
    node ${./check-executor.cjs} "$out/lib/chatgpt/resources/app.asar"
    runHook postInstallCheck
  '';

  # Electron dlopens libGL, so autoPatchelfHook cannot discover this dependency.
  postFixup = ''
    wrapProgram "$out/lib/chatgpt/codex-launcher" \
      --prefix LD_LIBRARY_PATH : "${libGL}/lib"
  '';
})
