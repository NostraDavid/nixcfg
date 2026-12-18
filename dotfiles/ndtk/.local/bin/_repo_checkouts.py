"""Fast-forward checkouts while preserving staged, unstaged and untracked changes."""

import os
import stat
import subprocess
from dataclasses import dataclass
from pathlib import Path

from repo_timestamps import allow_tracked_dprint_link
from structlog.stdlib import get_logger

logger = get_logger()


def _is_bare_repo(path: Path) -> bool:
    return (
        path.is_dir()
        and _run_git(
            path, ["rev-parse", "--is-bare-repository"], capture=True
        ).stdout.strip()
        == "true"
    )


def is_managed_repo(path: Path) -> bool:
    """Accept a bare repository or a recovered repository linked to trunk."""
    if _is_bare_repo(path):
        return True
    if (path / "index").exists() or (path / "index").is_symlink():
        return False
    trunk = path.parent / "trunk"
    if not (trunk / ".git").is_file():
        return False
    common = _run_git(
        trunk, ["rev-parse", "--path-format=absolute", "--git-common-dir"], capture=True
    )
    top = _run_git(path, ["rev-parse", "--show-toplevel"], capture=True)
    return (
        common.returncode == 0
        and top.returncode == 0
        and Path(common.stdout.strip()).resolve() == path.resolve()
        and Path(top.stdout.strip()).resolve() == trunk.resolve()
    )


def _normalize_recovered_repo(path: Path) -> None:
    config = path / "config"
    lock = path / "config.lock"
    fd = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    try:
        with os.fdopen(fd, "wb") as stream:
            os.fchmod(stream.fileno(), stat.S_IMODE(config.stat().st_mode))
            stream.write(config.read_bytes())
        for args in (["--unset-all", "core.worktree"], ["core.bare", "true"]):
            result = _run_git(
                path, ["config", "--file", str(lock), *args], capture=True
            )
            if result.returncode != 0:
                raise RuntimeError(f"cannot update {config}: {result.stdout.strip()}")
        lock.replace(config)
    finally:
        lock.unlink(missing_ok=True)


def prepare_bare_layout(repo_root: Path, *, dry_run: bool = False) -> tuple[bool, str]:  # noqa: C901, PLR0912 - keep the existing safety and error-handling flow intact
    """Keep old worktree references valid when moving the bare repository."""
    bare = repo_root / ".git"
    alias = repo_root / "worktree.git"
    if bare.is_symlink():
        return False, f"invalid .git symlink: {bare}"
    if alias.is_symlink():
        if alias.readlink() != Path(".git") or not bare.is_dir():
            return False, f"invalid worktree.git symlink: {alias}"
    elif alias.exists():
        if bare.exists():
            return False, f"both {bare} and {alias} exist"
        if not is_managed_repo(alias):
            return False, f"{alias} is not a supported Git repository"
        if not dry_run:
            if not _is_bare_repo(alias):
                _normalize_recovered_repo(alias)
            alias.rename(bare)
            try:
                alias.symlink_to(".git", target_is_directory=True)
            except OSError:
                bare.rename(alias)
                raise
    if bare.exists():
        if not is_managed_repo(bare):
            return False, f"{bare} is not a supported Git repository"
        if not alias.is_symlink() and not dry_run:
            alias.symlink_to(".git", target_is_directory=True)
        if not dry_run and not _is_bare_repo(bare):
            _normalize_recovered_repo(bare)
    return True, "bare layout ready"


def _run_git(
    repo_path: Path, args: list[str], *, capture: bool = False
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(  # noqa: S603 - arguments are passed directly without a shell
        ["git", "-C", str(repo_path), *args],  # noqa: S607 - the CLI intentionally resolves the executable via PATH
        check=False,
        stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
        stderr=subprocess.STDOUT if capture else subprocess.DEVNULL,
        text=True,
        timeout=300,
    )


@dataclass(frozen=True)
class Trunk:
    path: Path
    branch: str | None
    origin_branch: str | None
    checkouts: dict[str, Path]
    remote: str = "origin"


def _branch_paths(bare: Path) -> dict[str, Path]:
    result = _run_git(bare, ["worktree", "list", "--porcelain", "-z"], capture=True)
    if result.returncode:
        raise OSError(f"Cannot list worktrees in {bare}: {result.stdout}")
    checkouts: dict[str, Path] = {}
    for record in result.stdout.split("\0\0"):
        fields = record.split("\0")
        for field in fields:
            if field.startswith("branch refs/heads/"):
                name = field.removeprefix("branch refs/heads/")
                checkouts[name] = Path(fields[0].removeprefix("worktree "))
    return checkouts


def read_trunk(
    root: Path, remote_heads: set[str] | None = None, *, remote: str = "origin"
) -> Trunk | None:
    """Find the checkout by its registered path, including a detached HEAD."""
    path = (root / "trunk").resolve()
    if not (path / ".git").is_file():
        return None
    bare = root / ".git"
    checkouts = _branch_paths(bare if bare.is_dir() else root / "worktree.git")
    current = next(
        (name for name, checkout in checkouts.items() if checkout == path), None
    )
    origin = current
    if current and current not in {"main", "master"}:
        configured = _run_git(
            path, ["config", "--get", f"branch.{current}.remote"], capture=True
        )
        if configured.stdout.strip() == remote:
            merge = _run_git(
                path, ["config", "--get", f"branch.{current}.merge"], capture=True
            )
            origin = merge.stdout.strip().removeprefix("refs/heads/") or current
        # branch.autoSetupMerge=always can point a new topic at the local master.
        elif configured.returncode == 0 and configured.stdout.strip() != ".":
            origin = None
    if remote_heads is not None and origin not in remote_heads:
        origin = None
    return Trunk(path, current, origin, checkouts, remote)


def _advance_branch(trunk: Trunk, branch: str, *, dry_run: bool) -> bool:
    """Fast-forward an idle branch without moving HEAD or touching the index."""
    upstream = f"refs/remotes/{trunk.remote}/{branch}"
    local = f"refs/heads/{branch}"
    if dry_run:
        logger.info("branch_update", branch=branch, upstream=upstream, dry_run=True)
        return True
    ahead = _run_git(trunk.path, ["merge-base", "--is-ancestor", upstream, local])
    if ahead.returncode == 0:
        return True
    # A local fetch enforces fast-forward and refuses branches in use by a worktree.
    result = _run_git(
        trunk.path,
        [
            "fetch",
            "--no-tags",
            "--no-write-fetch-head",
            "--no-recurse-submodules",
            ".",
            f"{upstream}:{local}",
        ],
        capture=True,
    )
    if result.returncode:
        logger.warning(
            "branch_update_failed",
            branch=branch,
            worktree=str(trunk.path),
            output=result.stdout,
        )
        return False
    logger.info("branch_updated", branch=branch, worktree=str(trunk.path))
    return True


def sync_switched_trunk(
    trunk: Trunk | None, branches: list[str], *, dry_run: bool = False
) -> tuple[set[str], set[Path], bool]:
    """Handle the two branches separately when trunk is occupied."""
    primary = next((b for b in ("master", "main") if b in branches), None)
    if not trunk or trunk.branch == primary:
        return set(), set(), True
    if not primary and trunk.branch not in branches:
        return set(), set(), True
    handled = {trunk.branch} if trunk.branch else set()
    paths = {trunk.path}
    ok = True
    if primary:
        handled.add(primary)
        other = trunk.checkouts.get(primary)
        if other:
            paths.add(other)
            ok = update_checkout(
                other,
                dry_run=dry_run,
                upstream=f"refs/remotes/{trunk.remote}/{primary}",
                expected_branch=primary,
            )
        else:
            ok = _advance_branch(trunk, primary, dry_run=dry_run)

    if not trunk.origin_branch:
        return handled, paths, ok
    ref = f"refs/remotes/{trunk.remote}/{trunk.origin_branch}"
    if _run_git(trunk.path, ["show-ref", "--verify", "--quiet", ref]).returncode == 0:
        ok = (
            update_checkout(
                trunk.path, dry_run=dry_run, upstream=ref, expected_branch=trunk.branch
            )
            and ok
        )
    return handled, paths, ok


def _can_fast_forward(repo_path: Path, upstream: str) -> bool:
    """Check before stashing changes so divergent worktrees stay untouched."""
    advance = _run_git(
        repo_path, ["merge-base", "--is-ancestor", "HEAD", upstream], capture=True
    )
    if advance.returncode == 0:
        return True
    logger.warning(
        "checkout_update_failed",
        worktree=str(repo_path),
        upstream=upstream,
        reason="branches diverged, cannot fast-forward"
        if advance.returncode == 1
        else advance.stdout.strip(),
    )
    return False


def update_checkout(  # noqa: C901, PLR0911, PLR0912 - keep the existing safety and error-handling flow intact
    repo_path: Path,
    *,
    dry_run: bool = False,
    upstream: str | None = None,
    expected_branch: str | None = None,
) -> bool:
    bare = _run_git(repo_path, ["rev-parse", "--is-bare-repository"], capture=True)
    branch = _run_git(repo_path, ["symbolic-ref", "--quiet", "HEAD"], capture=True)
    if bare.stdout.strip() == "true" or branch.returncode != 0:
        return True
    if (
        expected_branch is not None
        and branch.stdout.strip() != f"refs/heads/{expected_branch}"
    ):
        logger.warning(
            "checkout_branch_mismatch",
            worktree=str(repo_path),
            expected=expected_branch,
            actual=branch.stdout.strip(),
        )
        return False
    if upstream is None:
        tracking = _run_git(
            repo_path,
            ["rev-parse", "--verify", "--symbolic-full-name", "@{upstream}"],
            capture=True,
        )
        if tracking.returncode != 0:
            logger.info(
                "checkout_update_skip", worktree=str(repo_path), reason="no upstream"
            )
            return True
        upstream = tracking.stdout.strip()
    if dry_run:
        logger.info(
            "checkout_update", worktree=str(repo_path), upstream=upstream, dry_run=True
        )
        return True

    git_dir = _run_git(repo_path, ["rev-parse", "--absolute-git-dir"], capture=True)
    status = _run_git(repo_path, ["status", "--porcelain"], capture=True)
    conflicts = _run_git(
        repo_path, ["diff", "--name-only", "--diff-filter=U"], capture=True
    )
    if (
        git_dir.returncode != 0
        or status.returncode != 0
        or conflicts.returncode != 0
        or conflicts.stdout.strip()
        or any(
            (Path(git_dir.stdout.strip()) / name).exists()
            for name in (
                "MERGE_HEAD",
                "CHERRY_PICK_HEAD",
                "REVERT_HEAD",
                "rebase-merge",
                "rebase-apply",
            )
        )
    ):
        logger.warning(
            "checkout_update_failed",
            worktree=str(repo_path),
            reason="cannot update checkout with unresolved conflicts or an operation in progress",
        )
        return False
    if (
        _run_git(
            repo_path, ["merge-base", "--is-ancestor", upstream, "HEAD"]
        ).returncode
        == 0
    ):
        return True

    if not _can_fast_forward(repo_path, upstream):
        return False

    stash = None
    if status.stdout.strip():
        previous = _run_git(
            repo_path, ["rev-parse", "--verify", "refs/stash"], capture=True
        )
        saved = _run_git(
            repo_path,
            [
                "stash",
                "push",
                "--include-untracked",
                "--message",
                f"repos update: {repo_path}",
            ],
            capture=True,
        )
        if saved.returncode != 0:
            logger.warning(
                "checkout_stash_failed", worktree=str(repo_path), output=saved.stdout
            )
            return False
        stash_ref = _run_git(
            repo_path, ["rev-parse", "--verify", "refs/stash"], capture=True
        )
        if (
            stash_ref.returncode != 0
            or stash_ref.stdout.strip() == (previous.stdout or "").strip()
        ):
            logger.warning(
                "checkout_stash_failed",
                worktree=str(repo_path),
                reason="could not identify saved stash; leaving checkout unchanged",
            )
            return False
        stash = stash_ref.stdout.strip()

    restored = True
    try:
        with allow_tracked_dprint_link(repo_path, upstream):
            merged = _run_git(
                repo_path,
                [
                    "merge",
                    "--ff-only",
                    "--no-autostash",
                    "--no-overwrite-ignore",
                    upstream,
                ],
                capture=True,
            )
        if merged.returncode != 0:
            logger.warning(
                "checkout_update_failed", worktree=str(repo_path), output=merged.stdout
            )
    finally:
        if stash is not None:
            applied = _run_git(
                repo_path, ["stash", "apply", "--index", stash], capture=True
            )
            restored = applied.returncode == 0
            if restored:
                # Stashes are shared by worktrees; drop only the entry we restored.
                entries = _run_git(
                    repo_path, ["stash", "list", "--format=%H %gd"], capture=True
                )
                for entry in (entries.stdout or "").splitlines():
                    oid, ref = entry.split(" ", 1)
                    if oid == stash:
                        dropped = _run_git(
                            repo_path, ["stash", "drop", ref], capture=True
                        )
                        if dropped.returncode != 0:
                            logger.warning(
                                "checkout_stash_drop_failed",
                                worktree=str(repo_path),
                                stash=stash,
                                output=dropped.stdout,
                            )
                        break
            else:
                logger.warning(
                    "checkout_restore_failed",
                    worktree=str(repo_path),
                    stash=stash,
                    reason="resolve conflicts before continuing; saved changes remain in stash",
                    output=applied.stdout,
                )
    return merged.returncode == 0 and restored
