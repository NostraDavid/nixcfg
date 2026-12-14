#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# dependencies = [
#   "dotenv==0.9.9",
#   "GitPython==3.2.1",
#   "niquests==3.21.2",
#   "structlog==26.1.0",
#   "click==8.5.0",
#   "pytest==9.1.1",
#   "pytest-cov==7.1.0",
#   "stamina==26.1.0"
# ]
# ///

"""Run directly to check repository commands without accessing remote services."""

import base64
import os
import runpy
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest.mock import Mock, patch

BIN = Path(__file__).resolve().parents[1] / ".local/bin"
PROVIDERS = tuple(
    path.stem.removeprefix("_repos_") for path in sorted(BIN.glob("_repos_*.py"))
)
SCRIPTS = (
    "find-uncommitted",
    "repos",
    "restore_repos",
    "save_cloned_repos",
)


def check_bare_layout() -> None:  # noqa: PLR0915 - keep the existing safety and error-handling flow intact
    sys.path.insert(0, str(BIN))
    from _repo_checkouts import prepare_bare_layout  # noqa: PLC0415 - this import is needed only by the test command
    from repo_timestamps import refresh_repository_tree  # noqa: PLC0415 - this import is needed only by the test command

    env = {
        key: value for key, value in os.environ.items() if not key.startswith("GIT_")
    }
    with (
        tempfile.TemporaryDirectory(prefix="repos-layout-") as directory,
        patch.dict(os.environ, env, clear=True),
    ):
        root = Path(directory)
        source = root / "source"
        repo = root / "project"
        repo.mkdir()

        def git(path: Path, *args: str) -> str:
            return subprocess.check_output(  # noqa: S603 - arguments are passed directly without a shell
                [  # noqa: S607 - the CLI intentionally resolves the executable via PATH
                    "git",
                    "-C",
                    str(path),
                    "-c",
                    "core.hooksPath=/dev/null",
                    "-c",
                    "user.name=Test",
                    "-c",
                    "user.email=test@example.invalid",
                    *args,
                ],
                env=env,
                stderr=subprocess.STDOUT,
                text=True,
            ).strip()

        git(root, "init", "-qb", "main", str(source))
        (source / "tracked").write_text("original\n")
        git(source, "add", "tracked")
        git(source, "commit", "-qm", "test: initial")
        git(root, "clone", "-q", "--bare", str(source), str(repo / "worktree.git"))
        git(repo / "worktree.git", "worktree", "add", "-q", str(repo / "trunk"), "main")
        trunk = repo / "trunk"
        (trunk / "tracked").write_text("uncommitted\n")
        original_head = git(trunk, "rev-parse", "HEAD")
        assert prepare_bare_layout(repo, dry_run=True)[0]
        assert not (repo / ".git").exists()
        assert not (repo / "worktree.git").is_symlink()
        with patch.object(Path, "symlink_to", side_effect=OSError("link failed")):
            try:
                prepare_bare_layout(repo)
            except OSError:
                pass
            else:
                raise AssertionError("expected symlink failure")
        assert (repo / "worktree.git").is_dir() and not (repo / ".git").exists()
        assert git(trunk, "rev-parse", "HEAD") == original_head
        assert prepare_bare_layout(repo)[0]
        assert (repo / "worktree.git").is_symlink()
        assert (repo / "worktree.git").readlink() == Path(".git")
        assert (repo / ".git").is_dir()
        assert git(trunk, "rev-parse", "HEAD") == original_head
        assert (trunk / "tracked").read_text() == "uncommitted\n"
        assert refresh_repository_tree(repo).worktrees_scanned == 1
        local = runpy.run_path(str(BIN / "_repos_local.py"))
        assert local["_get_worktree_layout_roots"](trunk) == (repo, repo)
        assert local["_list_worktree_paths"](trunk) == {trunk}
        assert local["_discover_repos"](repo) == [trunk]
        assert prepare_bare_layout(repo)[0]
        (repo / "worktree.git").unlink()
        assert prepare_bare_layout(repo)[0]
        assert (repo / "worktree.git").readlink() == Path(".git")
        (repo / "worktree.git").unlink()
        (repo / "worktree.git").mkdir()
        assert not prepare_bare_layout(repo)[0]
        assert (repo / ".git").is_dir() and (repo / "worktree.git").is_dir()

        recovered = root / "recovered"
        recovered.mkdir()
        old = recovered / "worktree.git"
        git(root, "clone", "-q", "--bare", str(source), str(old))
        git(old, "worktree", "add", "-q", str(recovered / "trunk"), "main")
        git(old, "config", "core.bare", "false")
        git(old, "config", "core.worktree", str(recovered / "trunk"))
        recovered_trunk = recovered / "trunk"
        (recovered_trunk / "tracked").write_text("recovered changes\n")
        (old / "index").write_bytes(b"preserve existing index")
        assert not prepare_bare_layout(recovered)[0]
        assert (old / "index").read_bytes() == b"preserve existing index"
        (old / "index").unlink()
        before_status = git(recovered_trunk, "status", "--porcelain")
        before_index = (old / "worktrees/trunk/index").read_bytes()
        assert prepare_bare_layout(recovered, dry_run=True)[0]
        (old / "config.lock").write_text("existing lock")
        try:
            prepare_bare_layout(recovered)
        except FileExistsError:
            pass
        else:
            raise AssertionError("expected existing config lock to block migration")
        assert (old / "config.lock").read_text() == "existing lock"
        assert not (recovered / ".git").exists()
        (old / "config.lock").unlink()
        assert prepare_bare_layout(recovered)[0]
        assert (recovered / "worktree.git").readlink() == Path(".git")
        assert git(recovered, "rev-parse", "--is-bare-repository") == "true"
        assert git(recovered_trunk, "status", "--porcelain") == before_status
        assert (recovered / ".git/worktrees/trunk/index").read_bytes() == before_index
        assert git(recovered_trunk, "rev-parse", "HEAD") == original_head
        assert (recovered_trunk / "tracked").read_text() == "recovered changes\n"
        assert local["_list_worktree_paths"](recovered_trunk) == {recovered_trunk}
        assert refresh_repository_tree(recovered).worktrees_scanned == 1


def check_provider_checkout_updates() -> None:  # noqa: C901, PLR0915 - keep the existing safety and error-handling flow intact
    sys.path.insert(0, str(BIN))
    local = runpy.run_path(str(BIN / "_repos_local.py"))
    sync_local = local["_sync_branch_worktrees"]
    sync_local.__globals__["ensure_dprint_config_link"] = lambda _path: False
    for provider in ("azure", "github"):
        module = runpy.run_path(str(BIN / f"_repos_{provider}.py"))
        assert module["branch_worktree_name"]("main", ["main"]) == "trunk"
        assert module["branch_worktree_name"]("main", ["main", "master"]) == "main"
        assert module["branch_worktree_name"]("master", ["main", "master"]) == "trunk"
        sync = module["clone_or_update_repo"]
        sync.__globals__["ensure_dprint_config_link"] = lambda _path: False
        for scenario, primary in (
            (scenario, primary)
            for scenario in ("dirty", "conflict", "diverged", "switched")
            for primary in ("master", "main")
        ):
            with tempfile.TemporaryDirectory(prefix=f"repos-{provider}-") as directory:
                root = Path(directory)
                source = root / "source"
                project = root / "project"
                repo = project / "source"
                env = {
                    key: value
                    for key, value in os.environ.items()
                    if not key.startswith("GIT_")
                }

                def git(path: Path, *args: str) -> str:
                    return subprocess.check_output(  # noqa: S603 - arguments are passed directly without a shell
                        [  # noqa: S607 - the CLI intentionally resolves the executable via PATH
                            "git",
                            "-C",
                            str(path),
                            "-c",
                            "core.hooksPath=/dev/null",
                            "-c",
                            "commit.gpgsign=false",
                            "-c",
                            "user.name=Local check",
                            "-c",
                            "user.email=check@example.invalid",
                            *args,
                        ],
                        env=env,  # noqa: B023 - helpers are called within the current loop iteration
                        stderr=subprocess.STDOUT,
                        text=True,
                    ).strip()

                def commit(path: Path, message: str) -> None:
                    git(path, "add", ".")
                    git(path, "commit", "-qm", message)

                def update() -> tuple:
                    return sync(  # noqa: B023 - helpers are called within the current loop iteration
                        str(source),  # noqa: B023 - helpers are called within the current loop iteration
                        repo if provider == "azure" else project,  # noqa: B023 - helpers are called within the current loop iteration
                        [
                            primary,  # noqa: B023 - helpers are called within the current loop iteration
                            "z-other",
                            *(["main"] if primary == "master" else []),  # noqa: B023 - helpers are called within the current loop iteration
                        ],
                        [],
                        False,
                        True,
                        False,
                        fetch_timeout=300,
                        **({"filter_refs": False} if provider == "azure" else {}),  # noqa: B023 - helpers are called within the current loop iteration
                    )

                with patch.dict(os.environ, env, clear=True):
                    git(root, "init", "-qb", primary, str(source))
                    (source / "file.txt").write_text("initial\n")
                    commit(source, "initial")
                    git(source, "branch", "z-other")
                    if primary == "master":
                        git(source, "branch", "main")
                    if provider == "azure":
                        git(source, "tag", "v1.0.0")
                        with patch.dict(
                            sync.__globals__,
                            list_remote_heads=Mock(
                                side_effect=AssertionError("unexpected SSH lookup")
                            ),
                            list_remote_tags=Mock(
                                side_effect=AssertionError("unexpected SSH lookup")
                            ),
                        ):
                            result = sync(
                                str(source),
                                repo,
                                None,
                                [],
                                True,
                                True,
                                False,
                            )
                        assert not (repo / "v1.0.0").exists()
                    else:
                        result = update()
                    assert result[-2], result
                    assert (repo / ".git").is_dir()
                    assert (repo / "worktree.git").is_symlink()
                    assert (repo / "worktree.git").readlink() == Path(".git")
                    trunk = repo / "trunk"
                    assert git(trunk, "branch", "--show-current") == primary
                    main_checkout = repo / "main" if primary == "master" else trunk
                    assert git(main_checkout, "branch", "--show-current") == "main"
                    if scenario == "switched":
                        git(trunk, "switch", "-qc", "feature/topic")
                        git(source, "switch", "-qc", "feature/topic")
                        (source / "feature.txt").write_text("feature\n")
                        commit(source, "feature change")
                        tip = git(source, "rev-parse", "HEAD")
                        git(source, "switch", "-q", primary)
                        (source / "primary.txt").write_text("primary\n")
                        commit(source, "primary change")
                        (trunk / "file.txt").write_text("staged\n")
                        git(trunk, "add", "file.txt")
                        (trunk / "file.txt").write_text("unstaged\n")
                        (trunk / "untracked.txt").write_text("keep\n")
                        result = update()
                        assert result[-2], result
                        assert git(trunk, "branch", "--show-current") == "feature/topic"
                        assert git(trunk, "rev-parse", "HEAD") == tip
                        assert git(trunk, "rev-parse", primary) == git(
                            source, "rev-parse", "HEAD"
                        )
                        assert not (trunk / "primary.txt").exists()
                        assert git(trunk, "show", ":file.txt") == "staged"
                        assert (trunk / "file.txt").read_text() == "unstaged\n"
                        assert (trunk / "untracked.txt").read_text() == "keep\n"
                        assert not (repo / "feature-topic").exists()
                        other = repo / "elsewhere"
                        git(trunk, "worktree", "add", "-q", str(other), primary)
                        (source / "primary.txt").write_text("new primary\n")
                        commit(source, "second primary change")
                        result = sync(
                            str(source),
                            repo if provider == "azure" else project,
                            None,
                            [],
                            True,
                            True,
                            True,
                            fetch_timeout=300,
                        )
                        assert result[-2], result
                        assert (other / "primary.txt").read_text() == "new primary\n"
                        assert git(trunk, "rev-parse", "HEAD") == tip
                        assert not (repo / "feature-topic").exists()
                        (other / "local.txt").write_text("unpushed\n")
                        commit(other, "local primary change")
                        unpushed = git(other, "rev-parse", "HEAD")
                        git(trunk, "worktree", "remove", str(other))
                        git(trunk, "switch", "--detach", "-q")
                        assert update()[-2]
                        assert git(trunk, "rev-parse", primary) == unpushed
                        (source / "primary.txt").write_text("diverged\n")
                        commit(source, "divergent primary change")
                        assert not update()[-2]
                        assert git(trunk, "rev-parse", primary) == unpushed
                        assert git(trunk, "branch", "--show-current") == ""
                        assert git(trunk, "rev-parse", "HEAD") == tip
                        continue
                    git(trunk, "worktree", "remove", str(trunk))
                    sync_local(
                        repo / "worktree.git",
                        prune_branch_worktrees=False,
                        dry_run=False,
                    )
                    assert git(trunk, "branch", "--show-current") == primary
                    if primary == "main":
                        git(trunk, "worktree", "move", str(trunk), str(repo / "main"))
                        trunk = repo / "main"
                        local["_SYNCED_WORKTREE_COMMON_DIRS"].clear()
                        sync_local(
                            repo / "worktree.git",
                            prune_branch_worktrees=False,
                            dry_run=False,
                        )
                        assert not (repo / "trunk").exists()
                    # Existing stashes and the second branch must survive any failure.
                    (trunk / "file.txt").write_text("old stash\n")
                    git(trunk, "stash", "push", "-qm", "existing stash")
                    old_stash = git(trunk, "rev-parse", "refs/stash")
                    if scenario == "diverged":
                        (trunk / "local.txt").write_text("local commit\n")
                        commit(trunk, "local commit")
                    head = git(trunk, "rev-parse", "HEAD")
                    if scenario == "dirty":
                        (trunk / "file.txt").write_text("staged\n")
                        git(trunk, "add", "file.txt")
                    (trunk / "file.txt").write_text("local changes\n")
                    (trunk / "untracked.txt").write_text("untracked\n")
                    (
                        source
                        / ("file.txt" if scenario == "conflict" else "remote.txt")
                    ).write_text("remote\n")
                    commit(source, "remote commit")
                    target = git(source, "rev-parse", "HEAD")
                    git(source, "branch", "-f", "z-other", target)
                    result = update()
                    assert result[-2] == (scenario == "dirty"), (
                        provider,
                        scenario,
                        result,
                    )
                    assert git(repo / "z-other", "rev-parse", "HEAD") == target
                    if scenario == "conflict":
                        assert (
                            git(trunk, "show", "refs/stash:file.txt") == "local changes"
                        )
                        assert "file.txt" in git(
                            trunk, "diff", "--name-only", "--diff-filter=U"
                        )
                        assert old_stash in git(trunk, "stash", "list", "--format=%H")
                    else:
                        assert (trunk / "file.txt").read_text() == "local changes\n"
                        assert (trunk / "untracked.txt").read_text() == "untracked\n"
                        assert git(trunk, "rev-parse", "refs/stash") == old_stash
                        assert git(trunk, "rev-parse", "HEAD") == (
                            head if scenario == "diverged" else target
                        )
                        if scenario == "dirty":
                            assert git(trunk, "show", ":file.txt") == "staged"
    print(
        "azure/github: switched trunk, dirty updates, staged/untracked preservation, conflicts and divergence passed"
    )


def check_tag_checkouts() -> None:
    sys.path.insert(0, str(BIN))
    env = {
        key: value for key, value in os.environ.items() if not key.startswith("GIT_")
    }
    for provider in ("github", "azure"):
        module = runpy.run_path(str(BIN / f"_repos_{provider}.py"))
        sync = module["clone_or_update_repo"]
        with tempfile.TemporaryDirectory(prefix=f"repos-tags-{provider}-") as directory:
            root = Path(directory)
            source = root / "source"
            target = root / "target"
            target.mkdir()

            def git(path: Path, *args: str) -> str:
                return subprocess.check_output(  # noqa: S603 - arguments are passed directly without a shell
                    [  # noqa: S607 - the CLI intentionally resolves the executable via PATH
                        "git",
                        "-C",
                        str(path),
                        "-c",
                        "core.hooksPath=/dev/null",
                        "-c",
                        "user.name=Test",
                        "-c",
                        "user.email=test@example.invalid",
                        *args,
                    ],
                    env=env,
                    stderr=subprocess.STDOUT,
                    text=True,
                ).strip()

            git(root, "init", "-qb", "master", str(source))
            git(source, "commit", "--allow-empty", "-qm", "test: initial")
            git(source, "tag", "v1.0.0")
            repo = target / "source"

            def update(*, prune: bool = False) -> tuple:
                return sync(  # noqa: B023 - helpers are called within the current loop iteration
                    str(source),  # noqa: B023 - helpers are called within the current loop iteration
                    repo if provider == "azure" else target,  # noqa: B023 - helpers are called within the current loop iteration
                    ["master"],
                    [],
                    True,
                    True,
                    prune,
                    fetch_timeout=300,
                    **({"filter_refs": False} if provider == "azure" else {}),  # noqa: B023 - helpers are called within the current loop iteration
                )

            with patch.dict(os.environ, env, clear=True):
                result = update()
                assert result[-2], result
                assert git(repo / ".git", "tag", "--list") == "v1.0.0"
                assert not (repo / "v1.0.0").exists()
                from click.testing import CliRunner  # noqa: PLC0415 - this import is needed only by the test command

                local = runpy.run_path(str(BIN / "_repos_local.py"))
                result = CliRunner().invoke(
                    local["cli"], ["checkout-tags", "--project", str(repo)]
                )
                assert result.exit_code == 0, result.output
                assert git(repo / "v1.0.0", "rev-parse", "HEAD") == git(
                    source, "rev-parse", "HEAD"
                )
                result = update(prune=True)
                assert result[-2], result
                assert (repo / "v1.0.0" / ".git").exists()


def check() -> None:  # noqa: C901, PLR0915 - keep the existing safety and error-handling flow intact
    check_bare_layout()
    check_tag_checkouts()
    check_provider_checkout_updates()
    with tempfile.TemporaryDirectory(prefix="ndtk-test-") as directory:
        root = Path(directory)
        # Commit hooks export Git paths that must not reach temporary repositories.
        env = {
            key: value
            for key, value in os.environ.items()
            if not key.startswith("GIT_")
        }
        env["UV_CACHE_DIR"] = subprocess.check_output(
            ["uv", "cache", "dir"],  # noqa: S607 - resolve uv via PATH as the CLI does
            text=True,
        ).strip()
        for key in ("AZDO_PAT", "AZDO_ORG_URL", "PYTHON_DOTENV_DISABLED"):
            env.pop(key, None)
        env["XDG_CONFIG_HOME"] = str(root / "config")
        env["XDG_STATE_HOME"] = str(root / "state")
        env["COLUMNS"] = "240"
        config = root / "config/ndtk"
        config.mkdir(parents=True)
        commands = root / "bin"
        commands.mkdir()
        for name in SCRIPTS:
            suffix = ".sh" if name == "repos" else ".py"
            (commands / name).symlink_to(BIN / f"{name}{suffix}")
        env["HOME"] = str(root / "home")
        helpers = root / "home/.local/bin"
        helpers.mkdir(parents=True)
        for provider in PROVIDERS:
            (helpers / f"_repos_{provider}.py").symlink_to(
                BIN / f"_repos_{provider}.py"
            )
        (helpers / "_repo_checkouts.py").symlink_to(BIN / "_repo_checkouts.py")

        def run(name: str, *args: str) -> subprocess.CompletedProcess[str]:
            return subprocess.run(  # noqa: S603 - arguments are passed directly without a shell
                [str(commands / name), *args],
                cwd=root,
                env=env,
                capture_output=True,
                text=True,
                check=False,
                timeout=60,
            )

        for name in SCRIPTS:
            result = run(name, "--help")
            assert result.returncode == 0, (name, result.stderr)
        for arguments in ((), ("-h",)):
            result = run("repos", *arguments)
            assert result.returncode == 0, result.stderr
            assert result.stdout == run("repos", "--help").stdout
        assert run("repos", "help").returncode == 2
        assert all(f"  {provider}\n" in result.stdout for provider in PROVIDERS)
        for provider in PROVIDERS:
            result = run("repos", provider, "--help")
            assert result.returncode == 0, (provider, result.stderr)
            assert f"repos {provider}" in result.stdout
            for command in ("check", "test"):
                assert command in result.stdout, (provider, command, result.stdout)
                command_help = run("repos", provider, command, "--help")
                assert command_help.returncode == 0, (
                    provider,
                    command,
                    command_help.stderr,
                )
            help_result = run("repos", provider)
            assert help_result.returncode == 0, (provider, help_result.stderr)
            assert help_result.stdout.strip() == result.stdout.strip(), provider
            assert run("repos", provider, "help").returncode == 2
            invalid = run("repos", provider, "unknown-command")
            assert invalid.returncode == 2, (provider, invalid.stderr)
            tests = run("repos", provider, "test")
            assert tests.returncode == 0, (provider, tests.stderr)
        result = run("repos", "unknown-provider")
        assert result.returncode == 2 and "Unknown provider" in result.stderr
        gh = commands / "gh"
        login_message = "To get started with GitHub CLI, please run: gh auth login"
        gh.write_text(f"#!/bin/sh\nprintf '%s\\n' '{login_message}' >&2\nexit 4\n")
        gh.chmod(0o755)
        with patch.dict(env, {"PATH": f"{commands}:{env['PATH']}"}):
            result = run("repos", "github", "clone", "--dry-run")
        gh.unlink()
        assert result.returncode == 4, result.stderr
        assert login_message in result.stderr, result.stderr
        assert result.stdout == ""
        for option in ("--clone-timeout", "--fetch-timeout", "--workers"):
            for value in ("0", "-1"):
                result = run("repos", "azure", "clone", option, value)
                assert result.returncode == 2, (option, value, result.stderr)
                assert "greater than zero" in result.stderr
        result = run("repos", "azure", "clone", "--workers", "invalid")
        assert result.returncode == 2 and "invalid int value" in result.stderr
        assert "--workers" in run("repos", "azure", "clone", "--help").stdout
        assert "(default: 4)" in run("repos", "azure", "clone", "--help").stdout
        for option in ("--work", "--worke"):
            result = run("repos", "azure", "clone", option, "8")
            assert result.returncode == 2 and "unrecognized arguments" in result.stderr
        assert "--dry-run" in run("repos", "local", "update", "--help").stdout
        assert "--checkout-tags" not in run("repos", "local", "update", "--help").stdout
        assert "checkout-tags" in run("repos", "local", "--help").stdout
        assert "--dry-run" in run("repos", "local", "checkout-tags", "--help").stdout
        assert "--checkout-tags" not in run("repos", "github", "clone", "--help").stdout
        assert "--checkout-tags" not in run("repos", "azure", "clone", "--help").stdout
        assert "dirty" in run("repos", "local", "--help").stdout
        assert "--project" in run("repos", "local", "dirty", "--help").stdout
        assert "--dry-run" in run("repos", "local", "clean-tags", "--help").stdout
        empty = root / "empty"
        empty.mkdir()
        result = run("repos", "local", "check", "--project", str(empty))
        assert result.returncode == 0, result.stderr
        dirty = run("repos", "local", "dirty", "--project", str(empty))
        assert dirty.returncode == 0 and dirty.stdout == "", dirty.stderr
        result = run("repos", "local", "update", "--project", str(empty), "--dry-run")
        assert result.returncode == 0, result.stderr
        assert list(empty.iterdir()) == []
        assert "--repos-file" in run("restore_repos", "restore", "--help").stdout
        assert "--checkout-tags" not in run("restore_repos", "restore", "--help").stdout
        state_file = root / "state/ndtk/repos.dat"
        assert (
            "SEARCH_DIR/repos.dat" in run("save_cloned_repos", "save", "--help").stdout
        )

        target = root / "checkout"
        result = run("restore_repos", "restore", str(target))
        assert result.returncode == 1, result.stderr
        assert str(config / "repos.dat") in result.stdout + result.stderr
        assert not target.exists()

        (root / ".env").write_text("AZDO_PAT=ignored\nAZDO_ORG_URL=ignored\n")
        result = run("repos", "azure", "check")
        assert result.returncode == 1, result.stderr
        assert str(config / "azure.env") in result.stderr
        assert "AZDO_PAT" in result.stderr and "AZDO_ORG_URL" in result.stderr
        assert "Configuration file missing" in result.stderr

        (config / "azure.env").write_text("AZDO_ORG_URL=https://example.test/org/\n")
        result = run("repos", "azure", "check")
        assert result.returncode == 1, result.stderr
        assert "Missing settings: AZDO_PAT." in result.stderr
        assert "Configuration file missing" not in result.stderr

        (config / "azure.env").write_text(
            "AZDO_ORG_URL=https://example.test/org/\nAZDO_PAT=file-token\n"
        )
        with patch.dict(os.environ, env, clear=True):
            azure = runpy.run_path(str(BIN / "_repos_azure.py"))
            configure = azure["configure_auth"]
            configure()
            assert configure.__globals__["API_BASE"] == "https://example.test/org/_apis"
            assert (
                configure.__globals__["basic_auth"]
                == base64.b64encode(b":file-token").decode()
            )
            os.environ["AZDO_PAT"] = "environment-token"
            configure()
            assert (
                configure.__globals__["basic_auth"]
                == base64.b64encode(b":environment-token").decode()
            )
        assert "file-token" not in result.stdout + result.stderr

        repos_file = config / "repos.dat"
        repos_file.write_text("# Empty list\n")
        assert run("restore_repos", "restore", str(target)).returncode == 0
        scan = root / "scan"
        scan.mkdir()
        result = run("save_cloned_repos", "save", str(scan))
        assert result.returncode == 0, result.stderr
        assert (scan / "repos.dat").read_text() == ""
        assert not state_file.exists()
        assert repos_file.read_text() == "# Empty list\n"
        explicit = root / "inventory.dat"
        assert (
            run(
                "save_cloned_repos", "save", str(scan), "--output", str(explicit)
            ).returncode
            == 0
        )
        assert explicit.is_file()
        assert (
            run(
                "restore_repos", "restore", "--repos-file", str(explicit), str(target)
            ).returncode
            == 0
        )

        helper = helpers / "_repos_github.py"
        helper.unlink()
        helper.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\nexit 7\n')
        helper.chmod(0o755)
        arguments = ("clone", "target with spaces", "--tags", "v1,v2")
        result = run("repos", "github", *arguments)
        assert result.returncode == 7
        assert result.stdout.splitlines() == list(arguments)
        assert result.stderr == ""

        extra = helpers / "_repos_custom-source.py"
        extra.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\nexit 7\n')
        extra.chmod(0o755)
        assert "  custom-source\n" in run("repos", "--help").stdout
        result = run("repos", "custom-source", *arguments)
        assert result.returncode == 7
        assert result.stdout.splitlines() == list(arguments)
        extra.chmod(0o644)
        assert "  custom-source\n" not in run("repos", "--help").stdout
        assert run("repos", "custom-source").returncode == 2
        assert run("repos", "../custom-source").returncode == 2
        for plugin in helpers.glob("_repos_*.py"):
            plugin.unlink()
        assert "  (none)\n" in run("repos", "--help").stdout

        env["XDG_CONFIG_HOME"] = ""
        env["XDG_STATE_HOME"] = ""
        env["HOME"] = str(root / "home")
        result = run("restore_repos", "check")
        assert result.returncode == 1, result.stderr
        assert str(root / "home/.config/ndtk/repos.dat") in result.stderr, result.stderr
        assert (
            "SEARCH_DIR/repos.dat" in run("save_cloned_repos", "save", "--help").stdout
        )
    print("ok")


if __name__ == "__main__":
    check()
