from __future__ import annotations

import importlib.util
import io
import os
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from types import ModuleType
from unittest.mock import Mock, patch

SCRIPT = Path(__file__).resolve().parents[1] / ".local/bin/project_picker.py"


def load_project_picker() -> ModuleType:
    spec = importlib.util.spec_from_file_location("project_picker_under_test", SCRIPT)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Cannot load {SCRIPT}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


project_picker = load_project_picker()


def setUpModule() -> None:
    # A commit hook can export the caller's index; fixtures must never use it.
    git_vars = subprocess.check_output(
        ["git", "rev-parse", "--local-env-vars"],  # noqa: S607
        text=True,
    ).splitlines()
    environment = patch.dict(
        os.environ,
        {k: v for k, v in os.environ.items() if k not in git_vars},
        clear=True,
    )
    environment.start()
    unittest.addModuleCleanup(environment.stop)


class WorktreeListingTests(unittest.TestCase):
    def test_project_selection_does_not_ask_for_worktree(self) -> None:
        root = Path("/repos/NostraDavid/nixcfg")
        with (
            patch.object(
                project_picker,
                "parse_args",
                return_value=Mock(project=True, query=[], dry_run=False),
            ),
            patch.object(project_picker, "require"),
            patch.object(
                project_picker,
                "discover_all_repos",
                return_value=[("NostraDavid/nixcfg", root)],
            ),
            patch.object(
                project_picker, "choose_with_fzf", return_value="NostraDavid/nixcfg"
            ) as choose,
            patch.object(
                project_picker,
                "list_worktrees",
                side_effect=AssertionError("worktree picker must not run"),
            ),
            patch("sys.stdout", new_callable=io.StringIO) as output,
        ):
            self.assertEqual(project_picker.main(), 0)
        self.assertEqual(output.getvalue().strip(), str(root))
        self.assertEqual(choose.call_count, 1)

    def test_bare_dot_git_is_not_listed_as_a_checkout(self) -> None:
        with TemporaryDirectory() as directory:
            root = Path(directory)
            bare = root / ".git"
            # Arguments are passed without a shell; preserve the existing command boundary.
            subprocess.run(  # noqa: S603
                # Tests deliberately resolve git through PATH.
                [  # noqa: S607
                    "git",
                    "init",
                    "--bare",
                    str(bare),
                ],
                check=True,
                capture_output=True,
            )
            (root / "worktree.git").symlink_to(".git")
            choices = project_picker.list_registered_worktrees(root / "worktree.git")
            self.assertEqual(choices, [])

    def test_worktree_names_are_computed_once_and_keep_collision_order(self) -> None:
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "worktree.git").mkdir()
            (root / "branches/old/feature/.git").mkdir(parents=True)
            (root / "tags/old/version/.git").mkdir(parents=True)
            registered = project_picker.WorktreeChoice(
                "main-here  [branch: main]", root / "main-here", "branch", "main", False
            )
            branches = ["feature/a", "feature-a", "main", "master", "tag-main", "tags"]
            tags = ["feature-a", "main", "skip-PR-123", "tags", "trunk"]
            with (
                patch.object(
                    project_picker,
                    "list_registered_worktrees",
                    return_value=[registered],
                ),
                patch.object(project_picker, "list_branch_refs", return_value=branches),
                patch.object(project_picker, "list_tag_refs", return_value=tags),
                patch.object(
                    project_picker,
                    "trunk_branch_name",
                    wraps=project_picker.trunk_branch_name,
                ) as trunk_name,
                patch.object(
                    project_picker,
                    "branch_worktree_name",
                    wraps=project_picker.branch_worktree_name,
                ) as branch_name,
            ):
                choices = project_picker.list_worktrees(root)
            trunk_name.assert_called_once_with(branches)
            self.assertEqual(branch_name.call_count, len(branches))
            self.assertEqual(
                [
                    (
                        choice.path.relative_to(root).as_posix(),
                        choice.kind,
                        choice.ref,
                        choice.can_create,
                    )
                    for choice in choices
                ],
                [
                    ("main-here", "branch", "main", False),
                    ("feature-a", "branch", "feature/a", True),
                    ("feature-a", "branch", "feature-a", True),
                    ("trunk", "branch", "master", True),
                    ("tag-main", "branch", "tag-main", True),
                    ("branch-tags", "branch", "tags", True),
                    ("tag-feature-a", "tag", "feature-a", True),
                    ("tag-tag-main", "tag", "main", True),
                    ("tag-tags", "tag", "tags", True),
                    ("tag-trunk", "tag", "trunk", True),
                    ("branches/old/feature", "branch", "old/feature", False),
                    ("tags/old/version", "tag", "old/version", False),
                ],
            )
            self.assertEqual(project_picker.trunk_branch_name(["main"]), "main")
            self.assertEqual(
                project_picker.branch_worktree_name("main", "main"), "trunk"
            )

    def test_cold_refresh_timeout_keeps_local_worktrees_available(self) -> None:
        with TemporaryDirectory() as directory:
            root = Path(directory)
            bare = root / "worktree.git"
            bare.mkdir()
            registered = project_picker.WorktreeChoice(
                "trunk  [branch: main]", root / "trunk", "branch", "main", False
            )
            with (
                patch.object(
                    project_picker,
                    "list_registered_worktrees",
                    return_value=[registered],
                ),
                patch.object(
                    project_picker, "list_branch_refs", return_value=[]
                ) as branches,
                patch.object(project_picker, "list_tag_refs", return_value=[]) as tags,
                patch.object(
                    project_picker,
                    "run",
                    side_effect=subprocess.TimeoutExpired("git fetch", 10),
                ) as run,
            ):
                self.assertEqual(project_picker.list_worktrees(root), [registered])
                run.assert_not_called()
                self.assertEqual(
                    project_picker.list_worktrees(root, refresh_empty=True),
                    [registered],
                )
            self.assertEqual(
                run.call_args.args[0][:5],
                ["git", "--git-dir", str(bare), "fetch", "--prune"],
            )
            self.assertEqual(
                run.call_args.kwargs["timeout"],
                project_picker.AUTO_FETCH_TIMEOUT_SECONDS,
            )
            self.assertEqual(branches.call_count, 3)
            self.assertEqual(tags.call_count, 3)

    def test_tag_worktrees_hide_duplicate_detached_choices(self) -> None:
        with TemporaryDirectory() as directory:
            repo_root = Path(directory)
            bare_dir = repo_root / "worktree.git"

            def git(*args: str, input_text: str | None = None) -> str:
                # Arguments are passed without a shell; preserve the existing command boundary.
                return subprocess.run(  # noqa: S603
                    # Tests deliberately resolve git through PATH.
                    [  # noqa: S607
                        "git",
                        "-c",
                        "user.name=Test",
                        "-c",
                        "user.email=test@example.com",
                        "--git-dir",
                        str(bare_dir),
                        *args,
                    ],
                    input=input_text,
                    check=True,
                    capture_output=True,
                    text=True,
                ).stdout.strip()

            git("init", "--bare")
            tree = git("hash-object", "-t", "tree", "--stdin", input_text="")
            commit = git("commit-tree", tree, "-m", "Initial commit")
            git("update-ref", "refs/heads/master", commit)
            git("update-ref", "refs/remotes/origin/feature", commit)
            git("worktree", "add", str(repo_root / "trunk"), "master")
            for tag in ("v1.0", "v1.1", "feature-PR-123"):
                git("tag", "-a", tag, commit, "-m", tag)
                git("worktree", "add", "--detach", str(repo_root / tag), tag)
            git("worktree", "add", "--detach", str(repo_root / "scratch"), commit)

            choices = project_picker.list_worktrees(repo_root)
            feature = next(choice for choice in choices if choice.ref == "feature")
            self.assertTrue(feature.can_create)
            self.assertFalse(feature.path.exists())
            self.assertEqual(project_picker.list_worktrees(repo_root / "missing"), [])

        self.assertCountEqual(
            [(choice.path.name, choice.kind, choice.ref) for choice in choices],
            [
                ("trunk", "branch", "master"),
                ("feature", "branch", "feature"),
                ("v1.0", "tag", "v1.0"),
                ("v1.1", "tag", "v1.1"),
                ("scratch", "detached", commit),
            ],
        )


class WorktreeAliasTests(unittest.TestCase):
    def test_global_miss_does_not_enumerate_remote_refs(self) -> None:
        with TemporaryDirectory() as directory:
            root = Path(directory)
            repos = []
            for index in range(12):
                repo = root / f"repo-{index}"
                (repo / "worktree.git").mkdir(parents=True)
                (repo / "trunk").mkdir()
                repos.append((f"org/{repo.name}", repo))

            def worktree_list(args: list[str]) -> subprocess.CompletedProcess[str]:
                self.assertEqual(args[3:], ["worktree", "list", "--porcelain"])
                trunk = Path(args[2]).parent / "trunk"
                output = f"worktree {trunk}\nHEAD abc123\nbranch refs/heads/main\n\n"
                return subprocess.CompletedProcess(args, 0, stdout=output)

            with patch.object(project_picker, "run", side_effect=worktree_list) as run:
                self.assertIsNone(
                    project_picker.resolve_worktree_query(repos, "absent", root)
                )
            self.assertEqual(run.call_count, len(repos))

    def test_global_aliases_keep_existing_paths_and_ambiguity(self) -> None:
        with TemporaryDirectory() as directory:
            root = Path(directory)
            first = root / "repo"
            second = root / "other-repo"
            tag_repo = root / "release-repo"
            repos = [
                ("org/repo", first),
                ("team/other-repo", second),
                ("org/release-repo", tag_repo),
            ]
            for repo in (first, second, tag_repo):
                (repo / "worktree.git").mkdir(parents=True)
            for name in ("trunk", "branch-checkouts", "some-ref"):
                (first / name).mkdir()
            (tag_repo / "tag-tag-build-release").mkdir()
            (second / "branches/legacy/branch/.git").mkdir(parents=True)
            (second / "tags/legacy/version/.git").mkdir(parents=True)
            (first / "ordinary-file").touch()
            outside = root / "external"
            outside.mkdir()
            registered = project_picker.WorktreeChoice(
                "external  [branch: local/topic]",
                outside,
                "branch",
                "local/topic",
                False,
            )
            detached = project_picker.WorktreeChoice(
                "tag-tag-build-release  [detached: 123abc]",
                tag_repo / "tag-tag-build-release",
                "detached",
                "123abc",
                False,
            )
            with (
                patch.object(
                    project_picker,
                    "list_registered_worktrees",
                    side_effect=lambda bare: {
                        first: [registered],
                        tag_repo: [detached],
                    }.get(bare.parent, []),
                ),
                patch.object(
                    project_picker,
                    "list_branch_refs",
                    return_value=[
                        "build-release",
                        "checkouts",
                        "main",
                        "missing",
                        "ordinary-file",
                        "some/ref",
                        "tag-build-release",
                    ],
                ),
                patch.object(
                    project_picker, "list_tag_refs", return_value=["build/release"]
                ),
            ):
                for query, path in (
                    ("main", first / "trunk"),
                    ("some/ref", first / "some-ref"),
                    ("some-ref", first / "some-ref"),
                    ("ref]", first / "some-ref"),
                    ("some-ref  [branch: some-ref]", first / "some-ref"),
                    ("build/release", tag_repo / "tag-tag-build-release"),
                    ("tag-tag-build-release", tag_repo / "tag-tag-build-release"),
                    ("123abc", None),
                    ("checkouts", first / "branch-checkouts"),
                    ("local-topic", outside),
                    ("legacy/branch", second / "branches/legacy/branch"),
                    ("legacy-version", second / "tags/legacy/version"),
                    ("ordinary-file", first / "ordinary-file"),
                    ("missing", None),
                ):
                    with self.subTest(query=query):
                        self.assertEqual(
                            project_picker.resolve_worktree_query(repos, query, root),
                            path,
                        )

                with patch.object(Path, "iterdir", side_effect=PermissionError):
                    self.assertEqual(
                        project_picker.resolve_worktree_query(
                            repos, "build/release", root
                        ),
                        tag_repo / "tag-tag-build-release",
                    )

                (second / "some-ref").mkdir()
                self.assertIsNone(
                    project_picker.resolve_worktree_query(repos, "some-ref", root)
                )
                self.assertEqual(
                    project_picker.resolve_worktree_query(repos, "some-ref", first),
                    first / "some-ref",
                )


class WorktreeUpstreamTests(unittest.TestCase):
    def test_existing_branch_worktree_refreshes_origin_upstream(self) -> None:
        with TemporaryDirectory() as directory:
            repo_root = Path(directory)
            bare_dir = repo_root / "worktree.git"
            bare_dir.mkdir()
            target = repo_root / "feature"
            (target / ".git").mkdir(parents=True)
            choice = project_picker.WorktreeChoice(
                "feature  [branch: feature]",
                target,
                "branch",
                "feature",
                True,
            )

            with (
                patch.object(project_picker, "remote_branch_exists", return_value=True),
                patch.object(
                    project_picker,
                    "run",
                    return_value=Mock(returncode=0, stdout="", stderr=""),
                ) as run,
            ):
                result = project_picker.ensure_worktree(repo_root, choice)

        self.assertTrue(result)
        run.assert_called_once_with(
            [
                "git",
                "-C",
                str(target),
                "branch",
                "--set-upstream-to",
                "origin/feature",
                "feature",
            ]
        )


if __name__ == "__main__":
    unittest.main()
