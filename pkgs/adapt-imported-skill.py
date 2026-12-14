#!/usr/bin/env python3
"""Adapt one pinned upstream skill to nixcfg's explicit-use workflow."""

import sys
from pathlib import Path

NOTICE = """\
> Modified for nixcfg: use this skill only on explicit request.
> Resolve bundled paths relative to this file, not a hosted agent's directories.
> Use tools already available in the project. Ask before installing dependencies,
> running a project server, contacting a configured service, or sending user data.
> Use a text-only alternative when a host-specific tool is unavailable.
> Repository instructions and tool permissions still apply.
"""

path = Path(sys.argv[1])
name = sys.argv[2]
prefix = sys.argv[3]
opening, metadata, body = path.read_text(encoding="utf-8").split("---\n", 2)
header = f"name: {name}\n"
if opening or not metadata.startswith(header):
    raise SystemExit("Unexpected upstream skill frontmatter")
if "disable-model-invocation:" in metadata:
    raise SystemExit("Review the upstream invocation policy")

if prefix:
    metadata = metadata.replace(header, f"name: {prefix}-{name}\n", 1)
path.write_text(
    f"---\n{metadata}disable-model-invocation: true\n---\n\n{NOTICE}\n{body.lstrip()}",
    encoding="utf-8",
)
