#!/usr/bin/env -S uv run --script

# /// script
# requires-python = ">=3.14"
# dependencies = [
#     "dotenv==0.9.9",
#     "GitPython==3.2.1",
#     "niquests==3.21.2",
#     "stamina==26.1.0",
#     "structlog==26.1.0",
# ]
# ///

import argparse
import base64
import datetime as dt
import os
import shlex
import shutil
import signal
import subprocess
import sys
from collections.abc import Generator
from concurrent.futures import ThreadPoolExecutor, as_completed
from contextlib import contextmanager, nullcontext
from pathlib import Path
from typing import Never
from urllib.parse import quote

import niquests as http
import stamina
import structlog
from _repo_checkouts import (
    Trunk,
    is_managed_repo,
    prepare_bare_layout,
    read_trunk,
    sync_switched_trunk,
    update_checkout,
)
from dotenv import load_dotenv
from git import Git, Repo
from git.exc import GitError
from repo_timestamps import parse_worktree_paths
from structlog.stdlib import get_logger

CONFIG_FILE = (
    Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    / "ndtk/azure.env"
)
ORG_URL = ""
API_BASE = ""
basic_auth = ""
HEADERS: dict[str, str] = {}

# --- CONSTANTS ---
PROJECT_ROOT = Path("~/dev").expanduser()
DEFAULT_WORKERS = 4
SSH_DEBUG = False

# Timeout values are in seconds.
HTTP_TIMEOUT = 15
GIT_TIMEOUT = 300
REMOTE_GIT_COMMANDS = {"clone", "fetch", "ls-remote"}
ALL_BRANCH_REFSPEC = "+refs/heads/*:refs/remotes/origin/*"
ALL_TAG_REFSPEC = "+refs/tags/*:refs/tags/*"
DEFAULT_BRANCHES = ("main", "master", "dev", "develop", "development")
BARE_REPO_DIR = ".git"
RESERVED_WORKTREE_NAMES = {
    BARE_REPO_DIR,
    "worktree.git",
    "branches",
    "tags",
    "checkouts",
}

logger = get_logger()


class GitRemoteError(RuntimeError):
    pass


class RetryableGitError(Exception):
    pass


def configure_logging() -> None:
    structlog.configure(
        processors=[
            structlog.contextvars.merge_contextvars,
            structlog.processors.add_log_level,
            structlog.processors.StackInfoRenderer(),
            structlog.dev.set_exc_info,
            structlog.dev.ConsoleRenderer(
                colors=sys.stdout.isatty() and not os.getenv("NO_COLOR")
            ),
        ],
    )


def configure_auth() -> None:
    global ORG_URL, API_BASE, basic_auth, HEADERS  # noqa: PLW0603 - shared CLI state is initialized at runtime
    try:
        load_dotenv(dotenv_path=CONFIG_FILE)
    except OSError as error:
        sys.exit(f"Cannot read configuration {CONFIG_FILE}: {error}")
    missing = [name for name in ("AZDO_ORG_URL", "AZDO_PAT") if not os.getenv(name)]
    if missing:
        message = f"Missing settings: {', '.join(missing)}."
        if not CONFIG_FILE.is_file():
            message = f"Configuration file missing: {CONFIG_FILE}. {message}"
        else:
            message = f"{CONFIG_FILE}: {message}"
        sys.exit(
            f"{message} Set them in the environment or copy {CONFIG_FILE}.example "
            f"to {CONFIG_FILE} and fill in the values."
        )
    ORG_URL = os.environ["AZDO_ORG_URL"]
    API_BASE = f"{ORG_URL.rstrip('/')}/_apis"
    basic_auth = base64.b64encode(f":{os.environ['AZDO_PAT']}".encode()).decode()
    HEADERS = {"Authorization": f"Basic {basic_auth}"}


def prioritize_repos(repos: list[dict]) -> list[dict]:
    def sort_key(repo: dict) -> tuple[int, str]:
        name = str(repo.get("name", ""))
        is_odin = name.lower().startswith("odin-")
        return (0 if is_odin else 1, name.lower())

    return sorted(repos, key=sort_key)


def git_ssh_command(repo_path: Path | None, timeout: int) -> str:
    command = os.environ.get("GIT_SSH_COMMAND")
    if not command:
        git = ["git"] if repo_path is None else ["git", "-C", str(repo_path)]
        config = subprocess.run(  # noqa: S603 - arguments are passed directly without a shell
            [*git, "config", "--get", "core.sshCommand"],
            check=False,
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        command = config.stdout.strip() or shlex.quote(os.getenv("GIT_SSH", "ssh"))
    return f"{command} -oBatchMode=yes" + (" -vvv" if SSH_DEBUG else "")


def run_git(  # noqa: C901 - keep the existing safety and error-handling flow intact
    args: list[str],
    repo_path: Path | None = None,
    capture: bool = False,
    git_configs: list[str] | None = None,
    timeout: int = GIT_TIMEOUT,
) -> subprocess.CompletedProcess[str]:
    base = ["git"]
    for config in git_configs or []:
        base += ["-c", config]
    if repo_path is not None:
        base += ["-C", str(repo_path)]
    env = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}
    if args[0] in REMOTE_GIT_COMMANDS:
        env["GIT_SSH_COMMAND"] = git_ssh_command(repo_path, timeout)
    try:
        for attempt in stamina.retry_context(
            on=RetryableGitError, timeout=120, wait_initial=1, wait_max=float("inf")
        ):
            with attempt:
                status, stdout, stderr = Git().execute(
                    base + args,
                    with_extended_output=True,
                    with_exceptions=False,
                    kill_after_timeout=timeout,
                    universal_newlines=True,
                    strip_newline_in_stdout=False,
                    env=env,
                )
                # GitPython's timeout text contains the command, including auth headers.
                if status != 0 and stderr.startswith("Timeout: the command "):
                    raise subprocess.TimeoutExpired(args[0], timeout)
                proc = subprocess.CompletedProcess(base + args, status, stdout, stderr)
                if not capture:
                    print(stdout, end="")
                if stderr and (SSH_DEBUG or not capture):
                    print(stderr, file=sys.stderr)
                output = (proc.stderr or proc.stdout or "").lower()
                if (
                    proc.returncode != 0
                    and args[0] in REMOTE_GIT_COMMANDS
                    and "permission denied" not in output
                    and "authentication failed" not in output
                    and any(
                        marker in output
                        for marker in (
                            "kex_exchange_identification",
                            "ssh_exchange_identification",
                            "connection reset",
                            "connection closed by",
                            "connection timed out",
                            "broken pipe",
                        )
                    )
                ):
                    if args[0] == "clone":
                        cleanup_partial(Path(args[-1]))
                    raise RetryableGitError(
                        f"temporary Git {args[0]} transport failure"
                    )
    except RetryableGitError:
        pass
    return proc


def run_git_with_git_dir(
    args: list[str],
    git_dir: Path,
    capture: bool = False,
    git_configs: list[str] | None = None,
) -> subprocess.CompletedProcess[str]:
    return run_git(
        ["--git-dir", str(git_dir), *args], capture=capture, git_configs=git_configs
    )


def repo_is_bare_repo(repo_path: Path) -> bool:
    try:
        with Repo(repo_path) as repo:
            return repo.bare
    except (GitError, OSError):
        return False


def has_local_repo(repo_root: Path) -> bool:
    return any(
        (repo_root / marker).exists(follow_symlinks=False)
        for marker in (BARE_REPO_DIR, "worktree.git")
    ) or (repo_root.is_dir() and repo_is_bare_repo(repo_root))


def cleanup_partial(repo_path: Path) -> None:
    if not repo_path.exists():
        return
    try:
        for root, dirs, files in os.walk(repo_path, topdown=False):
            for name in files:
                (Path(root) / name).unlink(missing_ok=True)
            for name in dirs:
                (Path(root) / name).rmdir()
        repo_path.rmdir()
    except Exception as e:  # noqa: BLE001
        logger.warning("cleanup_failed", repo_path=str(repo_path), error=str(e))


def get_projects() -> list[dict[str, str]]:
    url = f"{API_BASE}/projects?api-version=7.0"
    resp = http.get(url, headers=HEADERS, timeout=HTTP_TIMEOUT)
    resp.raise_for_status()
    return [{"id": p["id"], "name": p["name"]} for p in resp.json()["value"]]


def get_repos(project_id: str, project_name: str) -> list[dict]:
    url = f"{ORG_URL.rstrip('/')}/{quote(project_name)}/_apis/git/repositories?api-version=7.0"
    resp = http.get(url, headers=HEADERS, timeout=HTTP_TIMEOUT)
    resp.raise_for_status()
    repos = resp.json()["value"]
    return [
        repo for repo in repos if (repo.get("project") or {}).get("id") == project_id
    ]


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="repos azure",
        description=(
            f"Clone/update Azure DevOps repos using {BARE_REPO_DIR} plus flat branch and tag worktrees."
        ),
        epilog=f"Configuration: {CONFIG_FILE}. AZDO_ORG_URL and AZDO_PAT environment variables take precedence.",
    )
    commands = parser.add_subparsers(dest="command", title="commands")
    commands.add_parser(
        "check", help="Check required local setup without network access."
    )
    test_parser = commands.add_parser("test", help="Run network-free regression tests.")
    test_parser.add_argument("-v", "--verbose", action="store_true")
    root_parser = parser
    parser = commands.add_parser(
        "clone",
        help="Clone or update repositories and their worktrees.",
        allow_abbrev=False,
    )
    parser.add_argument(
        "--project",
        help="Only clone/update repositories in this Azure project (exact name, case-insensitive).",
    )
    parser.add_argument(
        "--repo",
        action="append",
        default=[],
        metavar="PROJECT/REPO",
        help="Only sync this repository. Repeat for multiple repositories. With --project, the repository name alone is enough.",
    )
    parser.add_argument(
        "--workers",
        type=int,
        default=DEFAULT_WORKERS,
        help=f"Maximum parallel repository updates across projects (default: {DEFAULT_WORKERS}).",
    )
    parser.add_argument(
        "--clone-timeout",
        type=int,
        default=GIT_TIMEOUT,
        help=f"Timeout in seconds per clone (default: {GIT_TIMEOUT}).",
    )
    parser.add_argument(
        "--fetch-timeout",
        type=int,
        default=GIT_TIMEOUT,
        help=f"Timeout in seconds per fetch (default: {GIT_TIMEOUT}).",
    )
    parser.add_argument(
        "--ssh-debug",
        action="store_true",
        help="Show verbose SSH diagnostics after each Git command.",
    )
    parser.add_argument(
        "--protocol",
        choices=("ssh", "http"),
        default="ssh",
        help="Preferred git transport for clone/update URLs (default: ssh).",
    )
    parser.add_argument(
        "--http",
        action="store_const",
        const="http",
        dest="protocol",
        help="Shortcut for --protocol http.",
    )
    parser.add_argument(
        "--ssh",
        action="store_const",
        const="ssh",
        dest="protocol",
        help="Shortcut for --protocol ssh.",
    )
    parser.add_argument(
        "--root",
        default=str(PROJECT_ROOT),
        help="Root folder for projects (default: ~/dev).",
    )
    parser.add_argument(
        "--no-filter",
        action="store_false",
        dest="filter_refs",
        help=f"Disable the default worktree filter ({', '.join(DEFAULT_BRANCHES)}; vX.Y.Z or X.Y.Z tags).",
    )
    parser.add_argument(
        "--branches",
        default=",".join(DEFAULT_BRANCHES),
        help=(
            "Comma-separated branch names for flat worktrees (used only when --no-all-branches is set)."
        ),
    )
    parser.add_argument(
        "--all-branches",
        action="store_true",
        default=True,
        help="Consider all remote branches for worktrees; the default filter still applies.",
    )
    parser.add_argument(
        "--no-all-branches",
        action="store_false",
        dest="all_branches",
        help="Only track branches listed in --branches.",
    )
    parser.add_argument(
        "--tags",
        default="",
        help="Comma-separated tags to fetch when --no-all-tags is set.",
    )
    parser.add_argument(
        "--all-tags",
        action="store_true",
        default=True,
        help="Fetch all remote tags (default: enabled).",
    )
    parser.add_argument(
        "--no-all-tags",
        action="store_false",
        dest="all_tags",
        help="Only track tags listed in --tags.",
    )
    parser.add_argument(
        "--worktrees",
        action="store_true",
        default=True,
        help="Sync branch worktrees (default: enabled).",
    )
    parser.add_argument(
        "--no-worktrees",
        action="store_false",
        dest="worktrees",
        help="Disable worktree sync and only update .git repositories.",
    )
    parser.add_argument(
        "--prune-worktrees",
        action="store_true",
        help="Remove stale flat worktrees not in target set.",
    )
    args = root_parser.parse_args(argv)
    if args.command == "clone" and args.workers <= 0:
        root_parser.error("workers must be greater than zero")
    if args.command == "clone" and (args.clone_timeout <= 0 or args.fetch_timeout <= 0):
        root_parser.error("clone and fetch timeouts must be greater than zero")
    if args.command is None:
        root_parser.print_help()
        raise SystemExit(0)
    if args.command == "clone":
        args.repo = repo_selection(args.repo, args.project, parser)
    return args


def repo_selection(
    names: list[str], project: str | None, parser: argparse.ArgumentParser
) -> dict[str, str]:
    selected = {}
    for value in names:
        name = f"{project}/{value}" if project and "/" not in value else value
        owner, _, repo = name.partition("/")
        if not owner or not repo or "/" in repo:
            parser.error(
                "--repo requires PROJECT/REPO or --project PROJECT --repo REPO"
            )
        if project and project.casefold() != owner.casefold():
            parser.error(f"--repo {name} is outside --project {project}")
        selected[name.casefold()] = name
    return selected


def select_clone_url(repo: dict[str, str], protocol: str) -> str | None:
    if protocol == "http":
        return repo.get("remoteUrl") or repo.get("sshUrl")
    return repo.get("sshUrl") or repo.get("remoteUrl")


def git_auth_configs(repo_url: str) -> list[str]:
    if not repo_url.startswith(("http://", "https://")):
        return []
    return [
        "credential.interactive=false",
        f"http.extraHeader=Authorization: Basic {basic_auth}",
    ]


def parse_csv(raw: str) -> list[str]:
    seen: set[str] = set()
    values: list[str] = []
    for part in raw.split(","):
        value = part.strip()
        if not value or value in seen:
            continue
        seen.add(value)
        values.append(value)
    return values


def sanitize_worktree_name(ref_name: str) -> str:
    return ref_name.strip().replace("/", "-")


def unique_worktree_name(name: str, occupied: set[str], prefix: str) -> str:
    candidate = name
    while candidate in occupied or candidate in RESERVED_WORKTREE_NAMES:
        candidate = f"{prefix}-{candidate}"
    return candidate


def branch_worktree_name(branch: str, branches: list[str]) -> str:
    trunk_branch = "master" if "master" in branches else "main"
    name = "trunk" if branch == trunk_branch else sanitize_worktree_name(branch)
    return unique_worktree_name(name, set(), "branch")


def ensure_branch_upstreams(bare_dir: Path, fetched: list[str] | None) -> list[str]:
    # A bare clone creates local branches without tracking, including filtered ones.
    with Repo(bare_dir) as repo:
        refs = {ref.path for ref in repo.refs}
        prefix = "refs/remotes/origin/"
        if fetched is None:
            fetched = sorted(
                ref.removeprefix(prefix)
                for ref in refs
                if ref.startswith(prefix) and ref != f"{prefix}HEAD"
            )
        keys = set(repo.git.config("--null", "--name-only", "--list").split("\0"))
        for branch in fetched:
            if (
                f"refs/heads/{branch}" not in refs
                or f"branch.{branch}.remote" in keys
                or f"branch.{branch}.merge" in keys
            ):
                continue
            repo.git.branch(
                "--set-upstream-to",
                f"{prefix}{branch}",
                "--",
                branch,
                kill_after_timeout=GIT_TIMEOUT,
            )
        return fetched


def branch_fetch_refspec(branch: str) -> str:
    return f"+refs/heads/{branch}:refs/remotes/origin/{branch}"


def tag_fetch_refspec(tag: str) -> str:
    return f"+refs/tags/{tag}:refs/tags/{tag}"


def list_remote_heads(repo_url: str, auth_configs: list[str]) -> set[str]:
    proc = run_git(
        ["ls-remote", "--heads", repo_url],
        capture=True,
        git_configs=auth_configs,
    )
    if proc.returncode != 0:
        raise GitRemoteError(
            f"list branches: {(proc.stderr or proc.stdout or 'git ls-remote failed').strip()}"
        )

    heads: set[str] = set()
    for line in proc.stdout.splitlines():
        parts = line.split()
        if len(parts) != 2:
            continue
        ref = parts[1].strip()
        prefix = "refs/heads/"
        if ref.startswith(prefix):
            heads.add(ref.removeprefix(prefix))
    return heads


def list_remote_tags(repo_url: str, auth_configs: list[str]) -> set[str]:
    proc = run_git(
        ["ls-remote", "--tags", "--refs", repo_url],
        capture=True,
        git_configs=auth_configs,
    )
    if proc.returncode != 0:
        raise GitRemoteError(
            f"list tags: {(proc.stderr or proc.stdout or 'git ls-remote failed').strip()}"
        )

    tags: set[str] = set()
    for line in proc.stdout.splitlines():
        parts = line.split()
        if len(parts) != 2:
            continue
        ref = parts[1].strip()
        prefix = "refs/tags/"
        if ref.startswith(prefix):
            tags.add(ref.removeprefix(prefix))
    return tags


def get_remote_default_branch(repo_url: str, auth_configs: list[str]) -> str | None:
    proc = run_git(
        ["ls-remote", "--symref", repo_url, "HEAD"],
        capture=True,
        git_configs=auth_configs,
    )
    if proc.returncode != 0:
        raise GitRemoteError(
            f"default branch: {(proc.stderr or proc.stdout or 'git ls-remote failed').strip()}"
        )

    for raw_line in proc.stdout.splitlines():
        line = raw_line.strip()
        if not line.startswith("ref: ") or not line.endswith("\tHEAD"):
            continue
        ref = line.removeprefix("ref: ").split("\t", 1)[0]
        prefix = "refs/heads/"
        if ref.startswith(prefix):
            return ref.removeprefix(prefix)
    return None


def resolve_selected_branches(
    repo_url: str,
    auth_configs: list[str],
    branches: list[str],
    remote_heads: set[str],
) -> list[str]:

    selected = [branch for branch in branches if branch in remote_heads]
    if selected:
        return selected

    default_branch = get_remote_default_branch(repo_url, auth_configs)
    if default_branch:
        return [default_branch]

    if remote_heads:
        return [min(remote_heads)]
    return []


def resolve_selected_tags(
    repo_url: str,
    auth_configs: list[str],
    tags: list[str],
    all_tags: bool,
) -> list[str]:
    remote_tags = list_remote_tags(repo_url, auth_configs)
    if all_tags:
        return sorted(remote_tags)
    return [tag for tag in tags if tag in remote_tags]


def ensure_fetch_refspecs(
    bare_dir: Path,
    branch_refspecs: list[str],
    include_all_tags: bool,
    tag_refspecs: list[str],
) -> None:
    refspecs = branch_refspecs + (
        [ALL_TAG_REFSPEC] if include_all_tags else tag_refspecs
    )
    with Repo(bare_dir) as repo, repo.config_writer() as config:
        section = 'remote "origin"'
        if config.has_option(section, "fetch"):
            config.remove_option(section, "fetch")
        for refspec in refspecs:
            config.add_value(section, "fetch", refspec)


def list_worktree_paths(bare_dir: Path, git_configs: list[str]) -> set[Path]:
    proc = run_git_with_git_dir(
        ["worktree", "list", "--porcelain"],
        bare_dir,
        capture=True,
        git_configs=git_configs,
    )
    if proc.returncode != 0:
        return set()

    return set(parse_worktree_paths(proc.stdout))


def local_branch_exists(bare_dir: Path, branch: str) -> bool:
    with Repo(bare_dir) as repo:
        return branch in repo.heads


def worktree_is_dirty(repo_path: Path) -> bool:
    try:
        with Repo(repo_path) as repo:
            return repo.is_dirty(untracked_files=True)
    except (GitError, OSError):
        return True


def ensure_branch_worktrees(
    bare_dir: Path,
    repo_root: Path,
    branches: list[str],
    git_configs: list[str],
    trunk: Trunk | None = None,
) -> tuple[bool, str, set[Path]]:
    handled, expected, updates_ok = sync_switched_trunk(trunk, branches)

    for branch in (name for name in branches if name not in handled):
        target = repo_root / branch_worktree_name(branch, branches)
        if (
            branch == "main"
            and not target.exists()
            and (repo_root / "main" / ".git").exists()
        ):
            target = repo_root / "main"
        expected.add(target)
        target.parent.mkdir(parents=True, exist_ok=True)

        if target.exists() and not (target / ".git").exists():
            return (
                False,
                f"branch worktree target exists but is not a git worktree: {target}",
                expected,
            )

        if not target.exists():
            if local_branch_exists(bare_dir, branch):
                add_args = ["worktree", "add", str(target), branch]
            else:
                add_args = [
                    "worktree",
                    "add",
                    "--track",
                    "-b",
                    branch,
                    str(target),
                    f"refs/remotes/origin/{branch}",
                ]

            add_proc = run_git_with_git_dir(
                add_args,
                bare_dir,
                capture=True,
                git_configs=git_configs,
            )
            if add_proc.returncode != 0:
                reason = (
                    add_proc.stderr or add_proc.stdout or "git worktree add failed"
                ).strip()
                return False, f"branch worktree add {branch}: {reason}", expected
            logger.info(
                "worktree_branch_add",
                target=str(target),
                branch=branch,
            )

        if not update_checkout(
            target, upstream=f"origin/{branch}", expected_branch=branch
        ):
            updates_ok = False
            continue
        logger.info(
            "worktree_branch_update",
            target=str(target),
            branch=branch,
        )

    reason = (
        "branch worktrees synced"
        if updates_ok
        else "branch checkout update failed; see warnings for worktree and saved stash"
    )
    return updates_ok, reason, expected


def prune_stale_worktrees(
    bare_dir: Path,
    git_configs: list[str],
    repo_root: Path,
    expected_paths: set[Path],
) -> None:
    existing = list_worktree_paths(bare_dir, git_configs)
    for worktree_path in sorted(existing):
        if worktree_path in expected_paths:
            continue
        if (
            worktree_path.parent != repo_root
            or worktree_path.name in RESERVED_WORKTREE_NAMES
        ):
            continue

        if (
            run_git(
                ["symbolic-ref", "--quiet", "HEAD"],
                worktree_path,
                git_configs=git_configs,
            ).returncode
            != 0
        ):
            continue

        if worktree_is_dirty(worktree_path):
            logger.warning(
                "worktree_prune_dirty_skip",
                worktree_path=str(worktree_path),
                reason="local changes detected; skipping prune to avoid data loss",
            )
            continue

        remove_proc = run_git_with_git_dir(
            ["worktree", "remove", str(worktree_path)],
            bare_dir,
            capture=True,
            git_configs=git_configs,
        )
        if remove_proc.returncode == 0:
            logger.info("worktree_pruned", worktree_path=str(worktree_path))

    run_git_with_git_dir(["worktree", "prune"], bare_dir, git_configs=git_configs)


def maybe_migrate_legacy_repo(repo_root: Path) -> tuple[bool, str]:
    bare_dir = repo_root / BARE_REPO_DIR
    if bare_dir.exists() or not repo_root.exists():
        return True, "no migration needed"

    if not repo_is_bare_repo(repo_root):
        return True, "no migration needed"

    return (
        False,
        f"{repo_root} is a legacy bare repository. Move it aside before syncing this repo into {BARE_REPO_DIR} plus flat worktree layout.",
    )


def clone_or_update_repo(  # noqa: C901, PLR0911, PLR0912, PLR0913, PLR0915, PLR0917 - keep the existing safety and error-handling flow intact; retain the existing caller interface
    repo_url: str,
    repo_root: Path,
    requested_branches: list[str] | None,
    requested_tags: list[str],
    all_tags: bool,
    sync_worktrees: bool,
    prune_worktrees_flag: bool,
    *,
    clone_timeout: int = GIT_TIMEOUT,
    fetch_timeout: int = GIT_TIMEOUT,
    filter_refs: bool = True,
) -> tuple[bool, str]:
    def _repo_identity(url: str) -> str:
        if not url:
            return ""
        u = url.rstrip("/")
        if ":" in u and "//" not in u:
            path_part = u.split(":", 1)[1]
        else:
            path_part = u.split("://", 1)[-1].split("/", 1)[-1]
        parts = [
            part for part in path_part.split("/") if part and part not in {"_git", "v3"}
        ]
        normalized = [part.removesuffix(".git") for part in parts]
        return "/".join(normalized[-2:])

    def urls_equivalent(a: str, b: str) -> bool:
        return bool(_repo_identity(a)) and _repo_identity(a) == _repo_identity(b)

    ok, reason = prepare_bare_layout(repo_root)
    if not ok:
        return False, reason
    ok, reason = maybe_migrate_legacy_repo(repo_root)
    if not ok:
        return False, f"legacy migration failed: {reason}"

    bare_dir = repo_root / BARE_REPO_DIR

    auth_configs = git_auth_configs(repo_url)

    if bare_dir.exists():
        if not is_managed_repo(bare_dir):
            return False, f"{bare_dir} exists but is not a bare git repo"

        with Repo(bare_dir) as repo:
            if "origin" not in repo.remotes:
                return False, "origin remote missing"
            origin = repo.remotes.origin
            if not urls_equivalent(origin.url, repo_url):
                return False, f"origin url mismatch ({origin.url} != {repo_url})"
            if origin.url != repo_url:
                origin.set_url(repo_url)
    else:
        bare_dir.parent.mkdir(parents=True, exist_ok=True)
        try:
            clone_proc = run_git(
                ["clone", "--bare", repo_url, str(bare_dir)],
                capture=True,
                git_configs=auth_configs,
                timeout=clone_timeout,
            )
        except subprocess.TimeoutExpired as error:
            cleanup_partial(bare_dir)
            return False, f"timeout during clone (>{error.timeout}s)"
        if clone_proc.returncode != 0:
            reason = (
                clone_proc.stderr or clone_proc.stdout or "git clone failed"
            ).strip()
            if bare_dir.exists():
                cleanup_partial(bare_dir)
            return False, reason
        logger.info("repo_cloned", repo_url=repo_url, git_dir=str(bare_dir))

    ok, reason = prepare_bare_layout(repo_root)
    if not ok:
        return False, reason

    try:
        remote_heads = None
        selected_branches = []
        if requested_branches is not None:
            remote_heads = list_remote_heads(repo_url, auth_configs)
            selected_branches = resolve_selected_branches(
                repo_url, auth_configs, requested_branches, remote_heads
            )
        selected_tags = (
            []
            if all_tags
            else resolve_selected_tags(repo_url, auth_configs, requested_tags, all_tags)
        )
    except GitRemoteError as error:
        return False, str(error)

    trunk = read_trunk(repo_root, remote_heads) if sync_worktrees else None
    fetched = None
    if requested_branches is None:
        branch_refspecs = [ALL_BRANCH_REFSPEC]
    else:
        fetched = selected_branches.copy()
        if trunk and trunk.origin_branch and trunk.origin_branch not in fetched:
            fetched.append(trunk.origin_branch)
        branch_refspecs = [branch_fetch_refspec(branch) for branch in fetched]

    tag_refspecs = [tag_fetch_refspec(tag) for tag in selected_tags]
    ensure_fetch_refspecs(
        bare_dir,
        branch_refspecs,
        include_all_tags=all_tags,
        tag_refspecs=tag_refspecs,
    )

    fetch_args = ["fetch", "--prune", "--prune-tags", "origin", *branch_refspecs]
    if all_tags:
        fetch_args.append(ALL_TAG_REFSPEC)
    else:
        fetch_args.extend(tag_refspecs)

    try:
        fetch_proc = run_git(
            fetch_args,
            bare_dir,
            capture=True,
            git_configs=auth_configs,
            timeout=fetch_timeout,
        )
    except subprocess.TimeoutExpired as error:
        return False, f"timeout during fetch (>{error.timeout}s)"

    if fetch_proc.returncode != 0:
        reason = (fetch_proc.stderr or fetch_proc.stdout or "git fetch failed").strip()
        return False, reason

    logger.info("repo_updated", git_dir=str(bare_dir))

    try:
        fetched = ensure_branch_upstreams(bare_dir, fetched)
        if requested_branches is None:
            selected_branches = fetched
    except (GitError, OSError) as error:
        return False, f"configure branch upstreams: {error}"

    if not sync_worktrees:
        return True, f"{BARE_REPO_DIR} updated"

    expected_paths: set[Path] = set()
    if filter_refs:
        selected_branches = [
            branch
            for branch in selected_branches
            if branch.casefold() in DEFAULT_BRANCHES
        ]

    branches_ok, branches_reason, branch_paths = ensure_branch_worktrees(
        bare_dir,
        repo_root,
        selected_branches,
        auth_configs,
        trunk,
    )
    expected_paths.update(branch_paths)
    if not branches_ok:
        return False, branches_reason

    if prune_worktrees_flag:
        prune_stale_worktrees(
            bare_dir,
            auth_configs,
            repo_root,
            expected_paths,
        )

    return True, "updated"


def retry_command(names: list[str]) -> str:
    # Keep the original clone options, replacing any previous repository selection.
    options = iter(sys.argv[2:])
    command = ["repos", "azure", "clone"]
    for option in options:
        if option == "--repo":
            next(options)
        elif not option.startswith("--repo="):
            command.append(option)
    for name in sorted(names):
        command.extend(["--repo", name])
    return shlex.join(command)


def summarize(
    total: int,
    successes: int,
    failures: list[tuple[str, str]],
    started_at: dt.datetime,
) -> None:
    elapsed = dt.datetime.now(dt.UTC) - started_at
    logger.info(
        "summary",
        total=total,
        updated=successes,
        failures=len(failures),
        elapsed=str(elapsed),
    )
    for repo_name, reason in failures:
        logger.error("summary_failure", repo_name=repo_name, reason=reason)
    if failures:
        print("Retry only failed repositories:", file=sys.stderr)
        print(retry_command([name for name, _ in failures]), file=sys.stderr)


@contextmanager
def paused_fsmonitor(repo_dirs: list[Path]) -> Generator[None]:  # noqa: C901 - keep the existing safety and error-handling flow intact
    count = int(os.environ.get("GIT_CONFIG_COUNT", "0"))
    overrides = {
        "GIT_CONFIG_COUNT": str(count + 1),
        f"GIT_CONFIG_KEY_{count}": "core.fsmonitor",
        f"GIT_CONFIG_VALUE_{count}": "false",
    }
    previous_env = {key: os.environ.get(key) for key in overrides}
    restart: list[Path] = []
    previous_handler = signal.signal(
        signal.SIGTERM, lambda signum, _frame: sys.exit(128 + signum)
    )
    try:
        os.environ.update(overrides)
        worktrees = {
            worktree
            for repo in repo_dirs
            for bare_dir in (repo / BARE_REPO_DIR, repo / "worktree.git")
            if bare_dir.is_dir() and not bare_dir.is_symlink()
            for worktree in list_worktree_paths(bare_dir, [])
            if (worktree / ".git").exists()
        }
        for worktree in sorted(worktrees):
            status = run_git(
                ["fsmonitor--daemon", "status"], worktree, capture=True, timeout=15
            )
            if status.returncode != 0:
                continue
            restart.append(worktree)
            stopped = run_git(
                ["fsmonitor--daemon", "stop"], worktree, capture=True, timeout=15
            )
            if stopped.returncode != 0:
                raise RuntimeError(
                    f"Cannot stop fsmonitor for {worktree}: {stopped.stderr}"
                )
            logger.info("fsmonitor_stopped", worktree=str(worktree))
        yield
    finally:
        active_error = sys.exception()
        for key, value in previous_env.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value
        failed = False
        for worktree in restart:
            if not (worktree / ".git").exists():
                continue
            try:
                started = run_git(
                    ["fsmonitor--daemon", "start"], worktree, capture=True, timeout=15
                )
                if started.returncode != 0:
                    raise RuntimeError(started.stderr)
                logger.info("fsmonitor_restarted", worktree=str(worktree))
            except (OSError, subprocess.TimeoutExpired, RuntimeError) as error:
                failed = True
                logger.exception(
                    "fsmonitor_restart_failed",
                    worktree=str(worktree),
                    reason=str(error),
                )
        signal.signal(signal.SIGTERM, previous_handler)
        if failed and active_error is None:
            raise RuntimeError(
                "Failed to restart fsmonitor; see fsmonitor_restart_failed"
            )


def run_tests(verbose: bool) -> int:  # noqa: C901 - keep the existing safety and error-handling flow intact
    import io  # noqa: PLC0415 - this import is needed only by the test command
    import tempfile  # noqa: PLC0415 - this import is needed only by the test command
    import unittest  # noqa: PLC0415 - this import is needed only by the test command
    from unittest.mock import patch  # noqa: PLC0415 - this import is needed only by the test command

    class AzureReposTests(unittest.TestCase):
        def setUp(self) -> None:
            stamina.set_testing(True, attempts=10)
            self.addCleanup(stamina.set_testing, False)

        def test_default_worktree_filter_and_opt_out(self) -> None:
            self.assertTrue(parse_args(["clone"]).filter_refs)
            self.assertFalse(parse_args(["clone", "--no-filter"]).filter_refs)
            branches = (
                "main",
                "master",
                "dev",
                "Develop",
                "development",
                "feature/dev",
                "hotfix",
                "develop-old",
            )
            tags = (
                "v0.0.0",
                "v1.2.3",
                "v1",
                "v1.2",
                "1.2.3",
                "V9.8.7",
                "v1.2.3-rc.1",
                "v1.2.3+build",
                "release/v2.0.0",
            )
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                source = root / "source"
                with Repo.init(source, initial_branch="main") as repo:
                    with repo.config_writer() as config:
                        config.set_value("core", "fsmonitor", False)
                        config.set_value("commit", "gpgsign", False)
                        config.set_value("user", "name", "Local check")
                        config.set_value("user", "email", "check@example.invalid")
                    (source / "file.txt").write_text("initial\n")
                    repo.index.add(["file.txt"])
                    repo.index.commit("initial", skip_hooks=True)
                    for branch in branches[1:]:
                        repo.create_head(branch)
                    for tag in tags:
                        repo.create_tag(tag)
                for enabled in (True, False):
                    target = root / str(enabled)
                    with self.subTest(filter_refs=enabled), paused_fsmonitor([target]):
                        ok, reason = clone_or_update_repo(
                            str(source),
                            target,
                            None,
                            [],
                            True,
                            True,
                            False,
                            filter_refs=enabled,
                        )
                        self.assertTrue(ok, reason)
                        paths = {
                            path.name
                            for path in target.iterdir()
                            if (path / ".git").exists()
                        }
                        expected = {
                            "main",
                            "trunk",
                            "dev",
                            "Develop",
                            "development",
                        }
                        if not enabled:
                            expected |= {
                                "feature-dev",
                                "hotfix",
                                "develop-old",
                            }
                        self.assertEqual(paths, expected)
                        with Repo(target / BARE_REPO_DIR) as repo:
                            self.assertEqual(
                                len(repo.remotes.origin.refs), len(branches)
                            )
                            self.assertEqual(len(repo.tags), len(tags))
                            self.assertEqual(
                                repo.git.rev_parse(
                                    "--symbolic-full-name", "feature/dev@{u}"
                                ),
                                "refs/remotes/origin/feature/dev",
                            )

        def test_repairs_only_missing_upstreams_for_fetched_branches(self) -> None:
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                source, target = root / "source", root / "target"
                with Repo.init(source, initial_branch="main") as repo:
                    repo.index.commit("initial", skip_hooks=True)
                    repo.create_head("feature/topic")
                    repo.create_head("dev")

                def sync(
                    branches: list[str] | None, *, worktrees: bool = False
                ) -> None:
                    ok, reason = clone_or_update_repo(
                        str(source), target, branches, [], True, worktrees, False
                    )
                    self.assertTrue(ok, reason)

                sync(None)
                self.assertFalse((target / "trunk").exists())
                with Repo(source) as repo:
                    repo.create_head("develop")
                with Repo(target / BARE_REPO_DIR) as repo:
                    git = repo.git
                    git.branch("--unset-upstream", "feature/topic")
                    git.branch("--set-upstream-to=origin/main", "dev")
                    git.branch("--no-track", "local-only", "main")
                    git.config("branch.autoSetupMerge", "false")
                    sync(["main"])
                    self.assertIsNone(repo.heads["feature/topic"].tracking_branch())
                    sync(None, worktrees=True)
                    self.assertEqual(
                        git.rev_parse("--symbolic-full-name", "feature/topic@{u}"),
                        "refs/remotes/origin/feature/topic",
                    )
                    self.assertEqual(
                        git.rev_parse("--symbolic-full-name", "dev@{u}"),
                        "refs/remotes/origin/main",
                    )
                    self.assertEqual(
                        git.rev_parse("--symbolic-full-name", "develop@{u}"),
                        "refs/remotes/origin/develop",
                    )
                    self.assertIsNone(repo.heads["local-only"].tracking_branch())
                self.assertFalse((target / "feature-topic").exists())

        def test_fsmonitor_restores_state_after_success_error_and_interrupt(
            self,
        ) -> None:
            for error, pruned in (
                (None, False),
                (RuntimeError("failure"), False),
                (KeyboardInterrupt(), False),
                (SystemExit(143), False),
                (None, True),
            ):
                with (
                    self.subTest(error=error, pruned=pruned),
                    tempfile.TemporaryDirectory() as directory,
                ):
                    project = Path(directory)
                    bare = project / "repo" / BARE_REPO_DIR
                    bare.mkdir(parents=True)
                    worktree = project / "repo" / "trunk"
                    worktree.mkdir()
                    (worktree / ".git").touch()
                    commands: list[str] = []
                    settings = {
                        "GIT_CONFIG_COUNT": "1",
                        "GIT_CONFIG_KEY_0": "core.fsmonitor",
                        "GIT_CONFIG_VALUE_0": "true",
                        "GIT_CONFIG_KEY_1": "original-key",
                        "GIT_CONFIG_VALUE_1": "original-value",
                    }

                    def monitor(
                        args: list[str],
                        *_args: object,
                        commands: list[str] = commands,
                        settings: dict[str, str] = settings,
                        **_kwargs: object,
                    ) -> subprocess.CompletedProcess[str]:
                        commands.append(args[1])
                        if args[1] == "start":
                            self.assertEqual(
                                {key: os.environ[key] for key in settings}, settings
                            )
                        else:
                            self.assertEqual(os.environ["GIT_CONFIG_VALUE_1"], "false")
                        return subprocess.CompletedProcess(args, 0, "", "")

                    with (
                        patch.dict(os.environ, settings),
                        patch(
                            f"{__name__}.list_worktree_paths",
                            return_value={bare, worktree},
                        ),
                        patch(f"{__name__}.run_git", side_effect=monitor),
                    ):
                        previous_handler = signal.getsignal(signal.SIGTERM)
                        expected = (
                            self.assertRaises(type(error))
                            if error is not None
                            else nullcontext()
                        )
                        with expected, paused_fsmonitor([project / "repo"]):
                            self.assertEqual(os.environ["GIT_CONFIG_COUNT"], "2")
                            if pruned:
                                (worktree / ".git").unlink()
                                worktree.rmdir()
                            if error is not None:
                                raise error
                        if error is not None:
                            self.assertIs(expected.exception, error)
                        self.assertEqual(
                            {key: os.environ[key] for key in settings}, settings
                        )
                        self.assertEqual(
                            signal.getsignal(signal.SIGTERM), previous_handler
                        )
                    self.assertEqual(
                        commands,
                        ["status", "stop"] if pruned else ["status", "stop", "start"],
                    )

        def test_fsmonitor_does_not_start_previously_stopped_daemons(self) -> None:
            with tempfile.TemporaryDirectory() as directory:
                project = Path(directory)
                bare = project / "repo" / BARE_REPO_DIR
                bare.mkdir(parents=True)
                worktree = project / "repo" / "trunk"
                worktree.mkdir()
                (worktree / ".git").touch()
                with (
                    patch(f"{__name__}.list_worktree_paths", return_value={worktree}),
                    patch(
                        f"{__name__}.run_git",
                        return_value=subprocess.CompletedProcess([], 1, "", ""),
                    ) as git,
                    paused_fsmonitor([project / "repo"]),
                ):
                    pass
                self.assertEqual(
                    [call.args[0] for call in git.call_args_list],
                    [["fsmonitor--daemon", "status"]],
                )

        def test_fsmonitor_cleanup_attempts_restart_when_stop_or_start_fails(
            self,
        ) -> None:
            for failed_command in ("stop", "start"):
                with (
                    self.subTest(command=failed_command),
                    tempfile.TemporaryDirectory() as directory,
                ):
                    project = Path(directory)
                    bare = project / "repo" / BARE_REPO_DIR
                    bare.mkdir(parents=True)
                    worktree = project / "repo" / "trunk"
                    worktree.mkdir()
                    (worktree / ".git").touch()
                    before = dict(os.environ)
                    previous_handler = signal.getsignal(signal.SIGTERM)

                    def monitor(
                        args: list[str],
                        *_args: object,
                        failed_command: str = failed_command,
                        **_kwargs: object,
                    ) -> subprocess.CompletedProcess[str]:
                        return subprocess.CompletedProcess(
                            args, int(args[1] == failed_command), "", "test failure"
                        )

                    with (
                        patch(
                            f"{__name__}.list_worktree_paths", return_value={worktree}
                        ),
                        patch(f"{__name__}.run_git", side_effect=monitor) as git,
                        self.assertRaises(RuntimeError),
                        paused_fsmonitor([project / "repo"]),
                    ):
                        pass
                    self.assertEqual(
                        [call.args[0][1] for call in git.call_args_list],
                        ["status", "stop", "start"],
                    )
                    self.assertEqual(dict(os.environ), before)
                    self.assertEqual(signal.getsignal(signal.SIGTERM), previous_handler)

        def test_existing_repo_uses_selected_transport_and_reports_lookup_failure(
            self,
        ) -> None:
            selected = "git@ssh.dev.azure.com:v3/org/project/repo"
            old = "https://dev.azure.com/org/project/_git/repo"
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                with Repo.init(root / BARE_REPO_DIR, bare=True) as repo:
                    repo.create_remote("origin", old)

                with (
                    patch(f"{__name__}.run_git") as run,
                    patch(f"{__name__}.list_remote_heads", return_value={"main"}),
                    patch(
                        f"{__name__}.resolve_selected_tags",
                        side_effect=GitRemoteError("list tags: Connection reset"),
                    ),
                ):
                    ok, reason = clone_or_update_repo(
                        selected, root, ["main"], [], False, False, False
                    )
                self.assertFalse(ok)
                self.assertEqual(reason, "list tags: Connection reset")
                with Repo(root / BARE_REPO_DIR) as repo:
                    self.assertEqual(repo.remotes.origin.url, selected)
                run.assert_not_called()

        def test_transient_ssh_failure_is_retried(self) -> None:
            failure = (
                128,
                "",
                "kex_exchange_identification: read: Connection reset by peer",
            )
            success = (0, "refs", "")
            with (
                patch(f"{__name__}.Git.execute", side_effect=[failure, success]) as run,
                patch.object(
                    stamina, "retry_context", wraps=stamina.retry_context
                ) as retries,
            ):
                result = run_git(["fetch", "origin"], capture=True)
            self.assertEqual((result.returncode, result.stdout, result.stderr), success)
            self.assertEqual(run.call_count, 2)
            retries.assert_called_once_with(
                on=RetryableGitError, timeout=120, wait_initial=1, wait_max=float("inf")
            )

        def test_ssh_retries_are_bounded_and_auth_errors_are_not_retried(self) -> None:
            for message, attempts in (
                ("Connection closed by 192.0.2.1 port 22", 10),
                ("Permission denied (publickey).", 1),
            ):
                result = (128, "", message)
                with (
                    self.subTest(message=message),
                    patch(f"{__name__}.Git.execute", return_value=result) as run,
                ):
                    proc = run_git(["fetch", "origin"], capture=True)
                    self.assertEqual(
                        (proc.returncode, proc.stdout, proc.stderr), result
                    )
                self.assertEqual(run.call_count, attempts)

        def test_clone_retry_cleans_only_its_partial_directory(self) -> None:
            with tempfile.TemporaryDirectory() as directory:
                target = Path(directory) / "worktree.git"
                keep = Path(directory) / "keep"
                keep.write_text("keep")
                calls = 0

                def clone(*_args: object, **_kwargs: object) -> tuple[int, str, str]:
                    nonlocal calls
                    self.assertFalse(target.exists())
                    target.mkdir()
                    calls += 1
                    return (128 if calls == 1 else 0, "", "Connection reset by peer")

                with patch(f"{__name__}.Git.execute", side_effect=clone):
                    result = run_git(
                        ["clone", "--bare", "ssh://example.test/repo", str(target)],
                        capture=True,
                    )
                self.assertEqual(result.returncode, 0)
                self.assertEqual(calls, 2)
                self.assertEqual(keep.read_text(), "keep")

        def test_failed_remote_lookups_are_reported(self) -> None:
            result = subprocess.CompletedProcess(
                [], 128, "", "Connection reset by peer"
            )
            for lookup in (
                list_remote_heads,
                list_remote_tags,
                get_remote_default_branch,
            ):
                with (
                    self.subTest(lookup=lookup.__name__),
                    patch(f"{__name__}.run_git", return_value=result),
                    self.assertRaisesRegex(RuntimeError, "Connection reset by peer"),
                ):
                    lookup("ssh://example.test/repo", [])

        def test_project_filter(self) -> None:
            for requested, expected, code in (
                ("nl-ttm-od", ["nl-ttm-od"], 0),
                ("TDC-AA", ["tdc-aa"], 0),
                ("missing", [], 1),
            ):
                with (
                    self.subTest(project=requested),
                    tempfile.TemporaryDirectory() as directory,
                    patch.object(
                        sys,
                        "argv",
                        [
                            "repos azure",
                            "clone",
                            "--root",
                            directory,
                            "--project",
                            requested,
                        ],
                    ),
                    patch(f"{__name__}.configure_auth"),
                    patch(
                        f"{__name__}.get_projects",
                        return_value=[
                            {"id": name, "name": name}
                            for name in ("other", "tdc-aa", "nl-ttm-od")
                        ],
                    ),
                    patch(f"{__name__}.get_repos", return_value=[]) as repos,
                    patch(f"{__name__}.summarize"),
                    patch(f"{__name__}.logger.error") as error,
                ):
                    self.assertEqual(main(), code)
                    self.assertEqual(
                        [call.args[1] for call in repos.call_args_list], expected
                    )
                    if code:
                        error.assert_called_once_with(
                            "project_not_found", project=requested
                        )
                    else:
                        error.assert_not_called()

        def test_priority_projects_are_processed_first(self) -> None:
            names = ["other-first", "tdc-aa", "other-last", "nl-ttm-od"]
            with (
                tempfile.TemporaryDirectory() as directory,
                patch.object(
                    sys,
                    "argv",
                    ["repos azure", "clone", "--root", directory, "--workers", "1"],
                ),
                patch(f"{__name__}.configure_auth"),
                patch(
                    f"{__name__}.get_projects",
                    return_value=[{"id": name, "name": name} for name in names],
                ),
                patch(
                    f"{__name__}.get_repos",
                    side_effect=lambda project_id, _name: [
                        {
                            "name": "repo",
                            "sshUrl": f"git@example.test:{project_id}/repo",
                        }
                    ],
                ),
                patch(
                    f"{__name__}.clone_or_update_repo", return_value=(True, "updated")
                ) as worker,
                patch(f"{__name__}.summarize"),
            ):
                self.assertEqual(main(), 0)
            self.assertEqual(
                [call.args[1].parent.name for call in worker.call_args_list],
                ["nl-ttm-od", "tdc-aa", "other-first", "other-last"],
            )

        def test_new_repos_are_processed_before_existing_repos(self) -> None:
            repos_by_project = {
                "first": ("odin-existing", "new"),
                "second": ("legacy", "retry"),
            }
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / "first/odin-existing/.git").mkdir(parents=True)
                (root / "second/legacy/worktree.git").mkdir(parents=True)
                (root / "second/retry").mkdir()
                with (
                    patch.object(
                        sys,
                        "argv",
                        ["repos azure", "clone", "--root", directory, "--workers", "1"],
                    ),
                    patch(f"{__name__}.configure_auth"),
                    patch(
                        f"{__name__}.get_projects",
                        return_value=[
                            {"id": name, "name": name} for name in repos_by_project
                        ],
                    ),
                    patch(
                        f"{__name__}.get_repos",
                        side_effect=lambda _id, name: [
                            {"name": repo, "sshUrl": f"git@example.test:{name}/{repo}"}
                            for repo in repos_by_project[name]
                        ],
                    ),
                    patch(
                        f"{__name__}.clone_or_update_repo", return_value=(True, "ok")
                    ) as worker,
                    patch(f"{__name__}.summarize"),
                ):
                    self.assertEqual(main(), 0)
                self.assertEqual(
                    [
                        str(call.args[1].relative_to(root))
                        for call in worker.call_args_list
                    ],
                    [
                        "first/new",
                        "second/retry",
                        "first/odin-existing",
                        "second/legacy",
                    ],
                )

        def test_retry_command_only_targets_failed_repositories(self) -> None:
            projects = [{"id": name, "name": name} for name in ("One Team", "Two")]
            names = ["ok", "api's service"]
            options = ["--http", "--workers=1", "--no-worktrees"]
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                options.extend(["--root", directory])
                for project in projects:
                    for name in names:
                        (root / project["name"] / name / ".git").mkdir(parents=True)
                with (
                    patch(f"{__name__}.configure_auth"),
                    patch(f"{__name__}.get_projects", return_value=projects),
                    patch(
                        f"{__name__}.get_repos",
                        return_value=[
                            {"name": name, "remoteUrl": f"https://example.test/{name}"}
                            for name in names
                        ],
                    ) as discover,
                    patch(
                        f"{__name__}.list_worktree_paths", return_value=set()
                    ) as inspected,
                    patch(
                        f"{__name__}.clone_or_update_repo",
                        side_effect=[
                            (False, "failed"),
                            (True, "ok"),
                            (True, "ok"),
                            (True, "ok"),
                        ],
                    ) as worker,
                    patch.object(sys, "stderr", io.StringIO()) as stderr,
                    patch.object(sys, "argv", ["repos azure", "clone", *options]),
                ):
                    self.assertEqual(main(), 1)
                    self.assertEqual(worker.call_count, 4)
                    command = shlex.split(stderr.getvalue().splitlines()[-1])
                    self.assertEqual(
                        command,
                        [
                            "repos",
                            "azure",
                            "clone",
                            *options,
                            "--repo",
                            "One Team/api's service",
                        ],
                    )
                    discover.reset_mock()
                    worker.reset_mock()
                    inspected.reset_mock()
                    worker.side_effect = None
                    worker.return_value = (True, "ok")
                    with patch.object(sys, "argv", ["repos azure", *command[2:]]):
                        self.assertEqual(main(), 0)
                    discover.assert_called_once_with("One Team", "One Team")
                    target = root / "One Team" / names[1]
                    inspected.assert_called_once_with(target / ".git", [])
                    self.assertEqual(worker.call_count, 1)
                    self.assertEqual(worker.call_args.args[1], target)

        def test_repo_selection_never_falls_back_to_the_whole_project(self) -> None:
            args = parse_args(["clone", "--project", "Alpha", "--repo", "api"])
            self.assertEqual(args.repo, {"alpha/api": "Alpha/api"})
            argv = [
                "repos azure",
                "clone",
                "--repo=Alpha/api",
                "--repo",
                "beta/web",
                "--http",
            ]
            with (
                patch.object(sys, "argv", argv),
                patch(f"{__name__}.configure_auth"),
                patch(
                    f"{__name__}.get_projects",
                    return_value=[{"id": "p", "name": "alpha"}],
                ),
                patch(
                    f"{__name__}.get_repos",
                    return_value=[{"name": "other", "sshUrl": "unused"}],
                ),
                patch(f"{__name__}.clone_or_update_repo") as worker,
                patch(f"{__name__}.summarize") as summary,
            ):
                self.assertEqual(main(), 1)
                worker.assert_not_called()
                self.assertEqual(summary.call_args.args[:2], (2, 0))
                self.assertEqual(
                    shlex.split(retry_command(["beta/web"])),
                    ["repos", "azure", "clone", "--http", "--repo", "beta/web"],
                )
            with (
                patch.object(sys, "stderr", io.StringIO()),
                self.assertRaises(SystemExit),
            ):
                parse_args(["clone", "--repo", "unqualified"])

        def test_retry_does_not_repeat_or_block_other_projects(self) -> None:
            from threading import Event  # noqa: PLC0415 - only used in tests

            other_finished = Event()
            calls: list[str] = []

            def execute(command: list[str], **_kwargs: object) -> tuple[int, str, str]:
                name = command[-1]
                calls.append(name)
                if name == "first" and calls.count(name) == 1:
                    if not other_finished.wait(timeout=5):
                        return 128, "", "second project blocked"
                    return 128, "", "connection reset by peer"
                if name == "second":
                    other_finished.set()
                return 0, "", ""

            def update(url: str, *_args: object, **_kwargs: object) -> tuple[bool, str]:
                result = run_git(["fetch", url], capture=True)
                return result.returncode == 0, result.stderr

            with (
                tempfile.TemporaryDirectory() as directory,
                patch.object(
                    sys,
                    "argv",
                    ["repos azure", "clone", "--root", directory, "--workers", "2"],
                ),
                patch(f"{__name__}.configure_auth"),
                patch(
                    f"{__name__}.get_projects",
                    return_value=[{"id": p, "name": p} for p in ("first", "second")],
                ),
                patch(
                    f"{__name__}.get_repos",
                    side_effect=lambda p, _: [{"name": "api", "sshUrl": p}],
                ),
                patch(f"{__name__}.clone_or_update_repo", side_effect=update),
                patch(f"{__name__}.git_ssh_command", return_value="ssh"),
                patch(f"{__name__}.Git.execute", side_effect=execute),
            ):
                self.assertEqual(main(), 0)
                self.assertCountEqual(calls, ["first", "first", "second"])

        def test_cli_log_format(self) -> None:
            for terminal in (True, False):
                with (
                    self.subTest(terminal=terminal),
                    patch.object(
                        sys, "argv", ["repos azure", "clone", "--project", "missing"]
                    ),
                    patch(f"{__name__}.configure_auth"),
                    patch(f"{__name__}.get_projects", return_value=[]),
                    patch.object(sys, "stdout", io.StringIO()) as output,
                    patch.object(output, "isatty", return_value=terminal),
                    patch.dict(os.environ, {"NO_COLOR": ""}),
                ):
                    self.assertEqual(main(), 1)
                    line = output.getvalue()
                    self.assertIn("project_not_found", line)
                    self.assertRegex(line, r"^(?:\x1b\[[\d;]*m)*\[")
                    self.assertEqual("\x1b[" in line, terminal)

        def test_ssh_debug_preserves_output_and_ssh_command(self) -> None:
            result = (128, "refs", "Permission denied (publickey).")
            for enabled in (False, True):
                with (
                    self.subTest(enabled=enabled),
                    patch(f"{__name__}.SSH_DEBUG", enabled),
                    patch.dict(os.environ, {"GIT_SSH_COMMAND": "ssh -i /tmp/test-key"}),
                    patch(f"{__name__}.Git.execute", return_value=result) as run,
                    patch("builtins.print") as output,
                ):
                    proc = run_git(["ls-remote", "origin"], capture=True)
                    self.assertEqual(
                        (proc.returncode, proc.stdout, proc.stderr), result
                    )
                    env = run.call_args.kwargs["env"]
                    self.assertEqual(env["GIT_TERMINAL_PROMPT"], "0")
                    self.assertEqual(
                        env["GIT_SSH_COMMAND"],
                        "ssh -i /tmp/test-key -oBatchMode=yes"
                        + (" -vvv" if enabled else ""),
                    )
                    if enabled:
                        output.assert_called_once_with(result[2], file=sys.stderr)
                    else:
                        output.assert_not_called()
            self.assertFalse(parse_args(["clone"]).ssh_debug)
            self.assertTrue(parse_args(["clone", "--ssh-debug"]).ssh_debug)

        def test_batch_ssh_preserves_repo_git_config(self) -> None:
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                git = Git(root)
                git.init()
                git.config("core.sshCommand", "ssh -i /tmp/test-key")
                with (
                    patch.dict(os.environ, {"GIT_SSH_COMMAND": ""}),
                    patch(f"{__name__}.SSH_DEBUG", False),
                    patch(f"{__name__}.Git.execute", return_value=(128, "", "")) as run,
                ):
                    run_git(["fetch", "origin"], repo_path=root, capture=True)
                    self.assertEqual(
                        run.call_args.kwargs["env"]["GIT_SSH_COMMAND"],
                        "ssh -i /tmp/test-key -oBatchMode=yes",
                    )

        def test_workers_default_and_override(self) -> None:
            self.assertEqual(parse_args(["clone"]).workers, 4)
            self.assertEqual(parse_args(["clone", "--workers", "1"]).workers, 1)
            self.assertEqual(parse_args(["clone", "--workers", "8"]).workers, 8)

        def test_clone_timeout_cleans_partial_clone(self) -> None:
            with tempfile.TemporaryDirectory() as directory:
                repo_root = Path(directory) / "repo"
                bare_dir = repo_root / BARE_REPO_DIR
                keep = Path(directory) / "keep.txt"
                keep.write_text("keep")

                def timeout_clone(args: list[str], **kwargs: object) -> Never:
                    bare_dir.mkdir(parents=True)
                    (bare_dir / "partial").write_text("incomplete")
                    raise subprocess.TimeoutExpired(
                        ["git", "-c", "http.extraHeader=never-print-this-token", *args],
                        kwargs["timeout"],
                    )

                with patch(f"{__name__}.run_git", side_effect=timeout_clone):
                    ok, reason = clone_or_update_repo(
                        "https://example.test/repo",
                        repo_root,
                        None,
                        [],
                        True,
                        False,
                        False,
                        clone_timeout=42,
                    )
                self.assertFalse(ok)
                self.assertEqual(reason, "timeout during clone (>42s)")
                self.assertNotIn("never-print-this-token", reason)
                self.assertFalse(bare_dir.exists())
                self.assertEqual(keep.read_text(), "keep")

        def test_worker_timeout_does_not_abort_other_repositories(self) -> None:
            timeout = subprocess.TimeoutExpired(
                ["git", "-c", "http.extraHeader=never-print-this-token"], 15
            )

            def process_repo(
                url: str, *_args: object, **_kwargs: object
            ) -> tuple[bool, str]:
                if url.endswith("/bad"):
                    raise timeout
                return True, "updated"

            with (
                tempfile.TemporaryDirectory() as directory,
                patch.object(
                    sys,
                    "argv",
                    ["repos azure", "clone", "--root", directory, "--workers", "2"],
                ),
                patch(
                    f"{__name__}.ThreadPoolExecutor", wraps=ThreadPoolExecutor
                ) as pool,
                patch(f"{__name__}.configure_auth"),
                patch(
                    f"{__name__}.get_projects",
                    return_value=[{"id": "p", "name": "project"}],
                ),
                patch(
                    f"{__name__}.get_repos",
                    return_value=[
                        {"name": "bad", "remoteUrl": "https://example.test/bad"},
                        {"name": "good", "remoteUrl": "https://example.test/good"},
                    ],
                ),
                patch(
                    f"{__name__}.clone_or_update_repo",
                    side_effect=process_repo,
                ) as worker,
                patch(f"{__name__}.summarize") as summary,
            ):
                self.assertEqual(main(), 1)
            pool.assert_called_once_with(max_workers=2)
            self.assertEqual(worker.call_count, 2)
            total, successes, failures, _ = summary.call_args.args
            self.assertEqual((total, successes), (2, 1))
            self.assertEqual(failures[0][0], "project/bad")
            self.assertIn("timeout", failures[0][1])
            self.assertNotIn("never-print-this-token", failures[0][1])

        def test_worktree_add_uses_long_git_timeout(self) -> None:
            with (
                tempfile.TemporaryDirectory() as directory,
                patch(f"{__name__}.local_branch_exists", return_value=True),
                patch(f"{__name__}.Git.execute") as run,
            ):
                repo_root = Path(directory) / "repo"
                run.side_effect = subprocess.TimeoutExpired(
                    ["git", "worktree", "add"], 300
                )
                with self.assertRaises(subprocess.TimeoutExpired):
                    ensure_branch_worktrees(
                        repo_root / BARE_REPO_DIR, repo_root, ["feature/gitignore"], []
                    )
                self.assertIn("worktree", run.call_args.args[0])
                self.assertIn("add", run.call_args.args[0])
                self.assertEqual(run.call_args.kwargs["kill_after_timeout"], 300)

        def test_git_uses_requested_timeout(self) -> None:
            with tempfile.TemporaryDirectory() as directory:
                git = Path(directory) / "git"
                git.write_text(
                    f"#!{sys.executable}\n"
                    "import sys, time\n"
                    "if sys.argv[1] == 'config':\n"
                    "    sys.exit(1)\n"
                    "time.sleep(2)\n"
                )
                git.chmod(0o755)
                with (
                    patch.dict(
                        os.environ,
                        {"PATH": f"{directory}{os.pathsep}{os.environ['PATH']}"},
                    ),
                    self.assertRaises(subprocess.TimeoutExpired) as raised,
                ):
                    run_git(["clone"], capture=True, timeout=1)
                self.assertEqual(raised.exception.timeout, 1)

        def test_clone_transport_preference_and_fallback(self) -> None:
            self.assertEqual(parse_args(["clone"]).protocol, "ssh")
            self.assertEqual(parse_args(["clone", "--http"]).protocol, "http")
            self.assertEqual(
                parse_args(["clone", "--protocol", "http"]).protocol, "http"
            )
            repo = {
                "remoteUrl": "https://example.test/repo",
                "sshUrl": "git@example.test:repo",
            }
            self.assertEqual(select_clone_url(repo, "http"), repo["remoteUrl"])
            self.assertEqual(select_clone_url(repo, "ssh"), repo["sshUrl"])
            self.assertEqual(
                select_clone_url({"remoteUrl": repo["remoteUrl"]}, "ssh"),
                repo["remoteUrl"],
            )
            self.assertIsNone(select_clone_url({}, "http"))

        def test_csv_removes_blanks_and_duplicates(self) -> None:
            self.assertEqual(
                parse_csv(" main, ,main,feature/x "), ["main", "feature/x"]
            )

        def test_reserved_worktree_name_is_protected(self) -> None:
            self.assertEqual(branch_worktree_name("master", ["master"]), "trunk")
            self.assertEqual(branch_worktree_name("main", ["main"]), "trunk")
            self.assertEqual(branch_worktree_name("main", ["main", "master"]), "main")
            self.assertEqual(
                branch_worktree_name("worktree.git", ["worktree.git"]),
                "branch-worktree.git",
            )

    suite = unittest.defaultTestLoader.loadTestsFromTestCase(AzureReposTests)
    result = unittest.TextTestRunner(verbosity=2 if verbose else 1).run(suite)
    return 0 if result.wasSuccessful() else 1


def main() -> int:
    global SSH_DEBUG  # noqa: PLW0603 - shared CLI state is initialized at runtime
    args = parse_args()
    configure_logging()
    if args.command == "test":
        return run_tests(args.verbose)
    SSH_DEBUG = getattr(args, "ssh_debug", False)
    configure_auth()
    if args.command == "check":
        if shutil.which("git") is None:
            print("missing executable: git", file=sys.stderr)
            return 1
        print("OK")
        return 0

    root = Path(args.root).expanduser()

    started_at = dt.datetime.now(dt.UTC)
    try:
        projects = sorted(
            get_projects(),
            key=lambda project: {"nl-ttm-od": 0, "tdc-aa": 1}.get(
                project["name"].lower(), 2
            ),
        )
    except Exception as e:  # noqa: BLE001
        sys.exit(f"Failed to list projects: {e}")

    if args.project:
        projects = [
            project
            for project in projects
            if project["name"].casefold() == args.project.casefold()
        ]
        if not projects:
            logger.error("project_not_found", project=args.project)
            return 1

    if args.repo:
        requested = {name.partition("/")[0] for name in args.repo}
        projects = [p for p in projects if p["name"].casefold() in requested]
    return sync_projects(projects, root, args, started_at)


def sync_projects(
    projects: list[dict], root: Path, args: argparse.Namespace, started_at: dt.datetime
) -> int:
    failures: list[tuple[str, str]] = []
    new_repos: list[tuple[str, Path]] = []
    existing_repos: list[tuple[str, Path]] = []
    missing = args.repo.copy()
    discovery_failed = False

    for project in projects:
        project_id = project["id"]
        project_name = project["name"]
        try:
            repos = get_repos(project_id, project_name)
        except Exception as e:  # noqa: BLE001
            discovery_failed = True
            logger.error(  # noqa: TRY400 - keep the existing concise diagnostic without a traceback
                "project_skipped",
                project_name=project_name,
                error=str(e),
            )
            continue

        project_dir = root / project_name
        for repo in prioritize_repos(repos):
            repo_name = repo["name"]
            key = f"{project_name}/{repo_name}".casefold()
            if args.repo and missing.pop(key, None) is None:
                continue
            clone_url = select_clone_url(repo, args.protocol)
            if not clone_url:
                logger.warning(
                    "repo_skipped_no_clone_url",
                    project_name=project_name,
                    repo_name=repo_name,
                )
                failures.append((f"{project_name}/{repo_name}", "no clone url"))
                continue

            repo_root = project_dir / repo_name
            batch = existing_repos if has_local_repo(repo_root) else new_repos
            batch.append((clone_url, repo_root))

    failures.extend(
        (name, "repository not found or unavailable") for name in missing.values()
    )
    successes = 0
    with (
        paused_fsmonitor([path for _, path in existing_repos]),
        ThreadPoolExecutor(max_workers=args.workers) as executor,
    ):
        for batch in (new_repos, existing_repos):
            future_map = {
                executor.submit(
                    sync_repo, clone_url, repo_root, args
                ): f"{repo_root.parent.name}/{repo_root.name}"
                for clone_url, repo_root in batch
            }
            for task in as_completed(future_map):
                repo_name = future_map[task]
                ok, reason = task.result()
                if ok:
                    successes += 1
                else:
                    failures.append((repo_name, reason))

    summarize(successes + len(failures), successes, failures, started_at)
    return 1 if failures or discovery_failed else 0


def sync_repo(
    clone_url: str, repo_root: Path, args: argparse.Namespace
) -> tuple[bool, str]:
    name = f"{repo_root.parent.name}/{repo_root.name}"
    try:
        with structlog.contextvars.bound_contextvars(repo_name=name):
            return clone_or_update_repo(
                clone_url,
                repo_root,
                None if args.all_branches else parse_csv(args.branches),
                parse_csv(args.tags),
                args.all_tags,
                args.worktrees,
                args.prune_worktrees,
                clone_timeout=args.clone_timeout,
                fetch_timeout=args.fetch_timeout,
                filter_refs=args.filter_refs,
            )
    except subprocess.TimeoutExpired as error:
        return False, f"timeout during Git operation (>{error.timeout}s)"
    except Exception as error:  # noqa: BLE001 - isolate worker failures without logging credentials from Git commands
        return False, f"Git operation failed: {type(error).__name__}"


if __name__ == "__main__":
    raise SystemExit(main())
