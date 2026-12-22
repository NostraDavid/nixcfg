"""Start one CBM connection in the current Git checkout, including linked trees."""

import fcntl
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

CBM = sys.argv[1]
CACHE = Path(
    os.environ.setdefault(
        "CBM_CACHE_DIR", str(Path.home() / ".cache/codebase-memory-mcp")
    )
)
STATE = CACHE / "nixcfg"
DAY = 86400
SETTINGS = {
    "ui_enabled": "false",
    "index_max_rss_mb": "2048",
    "auto_watch": "true",
    "watcher_enabled": "true",
    "ignore_worktrees": "false",
    "auto_index": "true",
}


def cbm(*args: str) -> str:
    # Stdin and stdout belong to the MCP client, even during cold startup.
    return subprocess.check_output(  # noqa: S603
        [CBM, *args], stdin=subprocess.DEVNULL, text=True, timeout=15
    )


def configure(*, force: bool) -> None:
    with (STATE / "settings").open("a+") as settings:
        fcntl.flock(settings, fcntl.LOCK_EX)
        settings.seek(0)
        desired = json.dumps(SETTINGS)
        if (
            not force
            and settings.read() == desired
            and (CACHE / "_config.db").is_file()
        ):
            return
        for key, value in SETTINGS.items():
            cbm("config", "set", key, value)
        settings.seek(0)
        settings.truncate()
        settings.write(desired)


def projects() -> dict[str, str]:
    result = {}
    offset = 0
    while True:
        page = json.loads(
            cbm(
                "cli",
                "list_projects",
                "--format",
                "json",
                "--metadata-only",
                "true",
                "--limit",
                "500",
                "--offset",
                str(offset),
            )
        )
        for project in page["projects"]:
            result[project["root_path"]] = project["name"]
        if not page["has_more"] or not page["returned"]:
            return result
        offset += page["returned"]


def refresh_checkout(root: Path) -> None:
    # CBM 0.13 adopts the current HEAD as the watch baseline. A clean checkout
    # can therefore keep serving an earlier commit after a disconnected pull.
    result = subprocess.run(  # noqa: S603
        [
            CBM,
            "cli",
            "index_status",
            "--project",
            str(root),
            "--verbose",
            "true",
            "--format",
            "json",
            "--diagnostics",
            "none",
        ],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        check=False,
        timeout=5,
    )
    if result.returncode:
        # A new checkout belongs to the server's normal, file-limited auto_index.
        return
    status = json.loads(result.stdout)
    if status.get("root_path") != str(root):
        return
    reasons = status.get("freshness", {}).get("reasons", [])
    if "indexed_checkout_mismatch" in reasons:
        cbm("cli", "index_repository", "--repo-path", str(root))


def prune() -> None:
    # Only registrations made here are candidates. Never remove an index just
    # because a drive is offline or a worktree has been temporarily moved.
    now = time.time()
    stamp = STATE / "last-scan"
    if stamp.exists() and now - stamp.stat().st_mtime < DAY:
        return
    stamp.touch()
    indexed = None
    removed = 0
    for marker in STATE.glob("*.worktree"):
        if now - marker.stat().st_mtime < 7 * DAY:
            continue
        root, git_dir = map(Path, json.loads(marker.read_text()))
        if (
            root.exists()
            or git_dir.exists()
            or not (git_dir.parent.parent / "HEAD").is_file()
        ):
            continue
        if indexed is None:
            indexed = projects()
        name = indexed.get(str(root))
        if name:
            # delete_project would also discard decisions stored alongside the graph.
            if (CACHE / f"{name}.db.adr.db").exists() or root.exists():
                continue
            # Keep large batches of retired checkouts off the MCP startup path.
            if removed >= 4:
                stamp.unlink()
                return
            cbm("cli", "delete_project", "--project", name)
            removed += 1
        marker.unlink()


def main() -> None:
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    maintenance = sys.argv[2:] == ["--configure"]
    configure(force=maintenance)
    if maintenance:
        return

    git = shutil.which("git")
    if not git:
        raise SystemExit("codebase-memory needs Git")
    checkout = subprocess.run(  # noqa: S603
        [
            git,
            "rev-parse",
            "--show-toplevel",
            "--absolute-git-dir",
            "--path-format=absolute",
            "--git-common-dir",
        ],
        capture_output=True,
        stdin=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    args = sys.argv[2:]
    if checkout.returncode:
        # A GUI may start in $HOME. The inspection profile never auto-indexes.
        args.append("--tool-profile=analysis")
    else:
        root, git_dir, common = map(Path, checkout.stdout.splitlines())
        os.chdir(root)
        with (STATE / "lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if git_dir.parent == common / "worktrees":
                key = hashlib.sha256(os.fsencode(root)).hexdigest()
                (STATE / f"{key}.worktree").write_text(
                    json.dumps([str(root), str(git_dir)])
                )
            try:
                prune()
            except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
                print(f"Skipping code graph cleanup: {error}", file=sys.stderr)
        try:
            refresh_checkout(root)
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            print(f"Code graph refresh failed: {error}", file=sys.stderr)
    os.execv(CBM, [CBM, *args])  # noqa: S606


if __name__ == "__main__":
    main()
