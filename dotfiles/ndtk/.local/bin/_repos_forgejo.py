#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# dependencies = [
#     "structlog==26.1.0",
# ]
# ///

from __future__ import annotations

import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, Request, build_opener

sys.path.insert(0, str(Path.home() / ".local" / "bin"))
import _repos_github as repos

HOST = repos.FORGEJO_HOST
CLIENT_FILE = repos.SITE / "discovery-client-id"
CLIENT_ID = (
    CLIENT_FILE.read_text().strip()
    if CLIENT_FILE.is_file()
    else "00000000-0000-4000-8000-000000000001"
)
ORIGIN = f"https://{HOST}"
API = f"{ORIGIN}/api/v1/user/repos"
OAUTH_HELPER = "git-credential-oauth"


class CredentialError(Exception):
    pass


def discovery_token() -> str:
    env = {
        key: value
        for key, value in os.environ.items()
        if not key.startswith("GIT_") and key != "FORGEJO_TOKEN"
    }
    config = (
        ("oauthClientId", CLIENT_ID),
        ("oauthAuthURL", "/login/oauth/authorize"),
        ("oauthTokenURL", "/login/oauth/access_token"),
    )
    env.update(
        GIT_CONFIG_NOSYSTEM="1",
        GIT_CONFIG_GLOBAL=os.devnull,
        GIT_CONFIG_COUNT=str(len(config)),
    )
    for index, (key, value) in enumerate(config):
        env[f"GIT_CONFIG_KEY_{index}"] = f"credential.{ORIGIN}.{key}"
        env[f"GIT_CONFIG_VALUE_{index}"] = value

    print(
        "Opening your browser to authorize Forgejo repository discovery…",
        file=sys.stderr,
    )
    try:
        # Ignore TMPDIR, which might point into the caller's checkout.
        with tempfile.TemporaryDirectory(dir="/tmp") as directory:
            cwd = Path(directory).resolve()
            env["GIT_CEILING_DIRECTORIES"] = str(cwd.parent)
            result = subprocess.run(  # noqa: S603 - fixed arguments, no shell
                [OAUTH_HELPER, "get"],
                input=f"protocol=https\nhost={HOST}\n\n".encode("ascii"),
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                cwd=cwd,
                env=env,
                check=False,
                timeout=180,
            )
    except FileNotFoundError:
        raise CredentialError(
            f"Forgejo OAuth is unavailable: {OAUTH_HELPER} was not found on PATH."
        ) from None
    except subprocess.TimeoutExpired:
        raise CredentialError(
            "Forgejo OAuth timed out waiting for browser authorization."
        ) from None
    except OSError:
        raise CredentialError("Could not run the Forgejo OAuth helper.") from None

    if result.returncode != 0:
        raise CredentialError("Forgejo OAuth failed. Check the browser and try again.")
    passwords = [
        line.removeprefix(b"password=")
        for line in result.stdout.split(b"\n")
        if line.startswith(b"password=")
    ]
    if len(passwords) != 1 or not re.fullmatch(rb"[!-~]+", passwords[0]):
        raise CredentialError("Forgejo OAuth did not return a valid access token.")
    return passwords[0].decode("ascii")


class RejectRedirects(HTTPRedirectHandler):
    def redirect_request(self, *_args: object, **_kwargs: object) -> None:
        return None


def repository_urls(token: str) -> list[str]:
    opener = build_opener(RejectRedirects())
    urls = []
    page = 1
    while True:
        request = Request(  # noqa: S310 - fixed HTTPS endpoint
            f"{API}?limit=50&page={page}",
            headers={"Authorization": f"Bearer {token}", "Accept": "application/json"},
        )
        with opener.open(request, timeout=30) as response:
            records = json.load(response)
        if not isinstance(records, list):
            raise TypeError("Forgejo returned an invalid repository list")
        for record in records:
            url = record["ssh_url"]
            name = repos.repo_path_part(url)
            if (
                repos.url_host(url) != HOST
                or (not url.startswith("ssh://") and ("://" in url or "::" in url))
                or len(name.split("/")) != 2
                or any(part in {"", ".", ".."} for part in name.split("/"))
            ):
                raise ValueError("Forgejo returned an invalid repository URL")
            urls.append(url)
        if len(records) < 50:
            return sorted(set(urls), key=str.casefold)
        page += 1


def run_tests(verbose: bool) -> int:
    import contextlib  # noqa: PLC0415 - used only by test
    import io  # noqa: PLC0415 - used only by test
    from unittest import mock  # noqa: PLC0415 - used only by test
    from urllib.request import HTTPSHandler  # noqa: PLC0415 - used only by test

    class Tests(unittest.TestCase):
        def test_oauth_handshake(self) -> None:
            checkout_dir = Path(__file__).resolve().parent
            stderr = io.StringIO()
            with (
                mock.patch.dict(
                    os.environ,
                    {
                        "DISPLAY": ":0",
                        "FORGEJO_TOKEN": "fixture-pat",
                        "GIT_CONFIG_COUNT": "1",
                        "GIT_CONFIG_KEY_0": "credential.helper",
                        "GIT_CONFIG_VALUE_0": "fixture-helper",
                        "GIT_CONFIG_GLOBAL": "/fixture/gitconfig",
                        "GIT_DIR": "/fixture/.git",
                        "GIT_TRACE": "1",
                        "GIT_TRACE2_EVENT": "1",
                        "TMPDIR": str(checkout_dir),
                    },
                    clear=True,
                ),
                mock.patch.object(
                    subprocess,
                    "run",
                    return_value=subprocess.CompletedProcess(
                        [],
                        0,
                        stdout=(
                            b"capability[]=authtype\nusername=oauth2\n"
                            b"password=fixture-token=\n"
                            b"oauth_refresh_token=fixture-refresh\n"
                        ),
                    ),
                ) as helper,
                contextlib.redirect_stderr(stderr),
            ):
                self.assertEqual(discovery_token(), "fixture-token=")
            self.assertIn("Opening your browser", stderr.getvalue())
            self.assertNotIn("fixture-", stderr.getvalue())
            cwd = helper.call_args.kwargs["cwd"]
            self.assertFalse(cwd.is_relative_to(checkout_dir))
            self.assertFalse(cwd.exists())
            helper.assert_called_once_with(
                ["git-credential-oauth", "get"],
                input=f"protocol=https\nhost={HOST}\n\n".encode("ascii"),
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                cwd=cwd,
                env={
                    "DISPLAY": ":0",
                    "TMPDIR": str(checkout_dir),
                    "GIT_CEILING_DIRECTORIES": str(cwd.parent),
                    "GIT_CONFIG_GLOBAL": os.devnull,
                    "GIT_CONFIG_NOSYSTEM": "1",
                    "GIT_CONFIG_COUNT": "3",
                    "GIT_CONFIG_KEY_0": f"credential.https://{HOST}.oauthClientId",
                    "GIT_CONFIG_VALUE_0": CLIENT_ID,
                    "GIT_CONFIG_KEY_1": f"credential.https://{HOST}.oauthAuthURL",
                    "GIT_CONFIG_VALUE_1": "/login/oauth/authorize",
                    "GIT_CONFIG_KEY_2": f"credential.https://{HOST}.oauthTokenURL",
                    "GIT_CONFIG_VALUE_2": "/login/oauth/access_token",
                },
                check=False,
                timeout=180,
            )

        def test_oauth_failures_are_redacted(self) -> None:
            invalid_output = "did not return a valid access token"
            cases = (
                (FileNotFoundError("fixture-private"), 0, b"", "was not found"),
                (OSError("fixture-private"), 0, b"", "Could not run"),
                (
                    subprocess.TimeoutExpired(
                        ["git-credential-oauth"],
                        180,
                        output=b"password=fixture-private\n",
                        stderr=b"fixture-private",
                    ),
                    0,
                    b"",
                    "timed out",
                ),
                (None, 1, b"password=fixture-private\n", "Forgejo OAuth failed"),
                (None, 0, b"", invalid_output),
                (None, 0, b"oauth_refresh_token=fixture-private\n", invalid_output),
                (None, 0, b"password=\n", invalid_output),
                (None, 0, b"password=fixture-private\npassword=\n", invalid_output),
                (None, 0, b"password=fixture-private \n", invalid_output),
                (None, 0, b"password=fixture-private\t\n", invalid_output),
                (None, 0, b"password=fixture-private\r\n", invalid_output),
                (None, 0, b"password=fixture-private\x7f\n", invalid_output),
                (None, 0, b"password=fixture-private\xff\n", invalid_output),
            )
            for index, (error, code, output, message) in enumerate(cases):
                stdout = io.StringIO()
                stderr = io.StringIO()
                with (
                    self.subTest(case=index),
                    mock.patch.dict(os.environ, {}, clear=True),
                    mock.patch.object(
                        subprocess,
                        "run",
                        side_effect=error,
                        return_value=subprocess.CompletedProcess(
                            [], code, stdout=output
                        ),
                    ),
                    mock.patch(f"{__name__}.repository_urls") as discover,
                    mock.patch.object(sys, "argv", ["repos", "clone"]),
                    contextlib.redirect_stdout(stdout),
                    contextlib.redirect_stderr(stderr),
                ):
                    self.assertEqual(main(), 1)
                    discover.assert_not_called()
                    self.assertEqual(stdout.getvalue(), "")
                    self.assertIn(message, stderr.getvalue())
                    self.assertNotIn("fixture-private", stderr.getvalue())

        def test_check_only_checks_executables(self) -> None:
            for available in (True, False):
                stdout = io.StringIO()
                stderr = io.StringIO()
                with (
                    self.subTest(available=available),
                    mock.patch.object(
                        shutil,
                        "which",
                        return_value="/fixture/executable" if available else None,
                    ) as which,
                    mock.patch.object(subprocess, "run") as helper,
                    mock.patch(f"{__name__}.repository_urls") as discover,
                    mock.patch.object(sys, "argv", ["repos", "check"]),
                    contextlib.redirect_stdout(stdout),
                    contextlib.redirect_stderr(stderr),
                ):
                    self.assertEqual(main(), 0 if available else 1)
                    self.assertEqual(
                        which.call_args_list,
                        [mock.call("git"), mock.call("git-credential-oauth")],
                    )
                    helper.assert_not_called()
                    discover.assert_not_called()
                    self.assertEqual(stdout.getvalue(), "OK\n" if available else "")
                    self.assertEqual(
                        stderr.getvalue(),
                        ""
                        if available
                        else "missing executable: git\nmissing executable: git-credential-oauth\n",
                    )

        def test_redirect_is_rejected(self) -> None:
            redirect = mock.Mock(code=302, msg="Found")
            redirect.info.return_value = {"Location": "https://other.invalid/repos"}
            with (
                mock.patch.object(
                    HTTPSHandler, "https_open", return_value=redirect
                ) as request,
                self.assertRaises(HTTPError) as raised,
            ):
                repository_urls("fixture-token")
            raised.exception.close()
            self.assertEqual(raised.exception.code, 302)
            self.assertEqual(request.call_count, 1)
            self.assertEqual(
                request.call_args.args[0].full_url, f"{API}?limit=50&page=1"
            )
            self.assertEqual(
                request.call_args.args[0].get_header("Authorization"),
                "Bearer fixture-token",
            )

        def test_repository_url_must_use_ssh(self) -> None:
            for url in (
                f"https://{HOST}/owner/repo.git",
                f"{HOST}::owner/repo.git",
            ):
                with (
                    self.subTest(url=url),
                    mock.patch(f"{__name__}.build_opener") as opener,
                    self.assertRaisesRegex(ValueError, "invalid repository URL"),
                ):
                    opener.return_value.open.return_value = io.BytesIO(
                        json.dumps([{"ssh_url": url}]).encode("utf-8")
                    )
                    repository_urls("fixture-token")

        def test_pagination(self) -> None:
            record = {"ssh_url": f"ssh://forgejo@{HOST}:2222/owner/repo.git"}
            pages = [io.BytesIO(json.dumps([record] * 50).encode()), io.BytesIO(b"[]")]
            with mock.patch(f"{__name__}.build_opener") as opener:
                request = opener.return_value.open
                request.side_effect = pages
                self.assertEqual(repository_urls("test"), [record["ssh_url"]])
                self.assertEqual(request.call_count, 2)

    suite = unittest.defaultTestLoader.loadTestsFromTestCase(Tests)
    suite.addTests(unittest.defaultTestLoader.loadTestsFromTestCase(SyncTests))
    suite.addTests(unittest.defaultTestLoader.loadTestsFromTestCase(ForgejoRemoteTests))
    result = unittest.TextTestRunner(verbosity=2 if verbose else 1).run(suite)
    return 0 if result.wasSuccessful() else 1


class SyncTests(unittest.TestCase):
    def test_first_repo_finishes_before_parallel_sync(self) -> None:
        from unittest import mock  # noqa: PLC0415 - used only by test

        urls = ["first", "second"]
        with (
            mock.patch.object(sys, "argv", ["repos", "clone", "--dry-run"]),
            mock.patch.dict(os.environ, {"GIT_CONFIG_COUNT": "0"}),
            mock.patch(f"{__name__}.discovery_token"),
            mock.patch(f"{__name__}.repository_urls", return_value=urls),
            mock.patch.object(
                repos,
                "clone_or_update_repo",
                return_value=("first", False, "error"),
            ) as sync,
            mock.patch.object(concurrent.futures, "ThreadPoolExecutor") as pool,
        ):
            calls = mock.Mock()
            calls.attach_mock(sync, "sync")
            calls.attach_mock(pool, "pool")
            self.assertEqual(main(), 1)
            self.assertEqual(os.environ["GIT_CONFIG_KEY_0"], "lfs.ssh.automultiplex")
            self.assertEqual(os.environ["GIT_CONFIG_VALUE_0"], "false")
            self.assertEqual(calls.mock_calls[0][0], "sync")
            self.assertEqual(sync.call_args.args[0], "first")
            self.assertEqual(
                pool.return_value.__enter__.return_value.map.call_args.args[1],
                ["second"],
            )


class ForgejoRemoteTests(unittest.TestCase):
    url = f"ssh://forgejo@{HOST}:2222/owner/repo.git"

    def setUp(self) -> None:
        from unittest import mock  # noqa: PLC0415 - used only by test

        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.source = self.root / "source"
        self.bare = self.root / "owner/repo/.git"
        self.trunk = self.bare.parent / "trunk"
        # Use real Git against a local upload-pack, without SSH or user config.
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        env.update(
            GIT_CONFIG_NOSYSTEM="1",
            GIT_CONFIG_GLOBAL=os.devnull,
            GIT_AUTHOR_NAME="Test",
            GIT_AUTHOR_EMAIL="test@example.invalid",
            GIT_COMMITTER_NAME="Test",
            GIT_COMMITTER_EMAIL="test@example.invalid",
            DPRINT_CONFIG_DIR=str(self.root / "dprint"),
            GIT_SSH_VARIANT="ssh",
            GIT_SSH_COMMAND="sh -c 'exec git upload-pack \"$TEST_SOURCE\"'",
            TEST_SOURCE=str(self.source),
        )
        self.enterContext(mock.patch.dict(os.environ, env, clear=True))
        self.enterContext(mock.patch.object(repos, "logger"))
        self.checkout_logger = self.enterContext(mock.patch("_repo_checkouts.logger"))
        self.git(self.root, "init", "-qb", "master", str(self.source))
        self.git(self.source, "commit", "--allow-empty", "-qm", "initial")
        self.git(self.root, "init", "-q", "--bare", str(self.bare))
        self.git(self.bare, "remote", "add", "forgejo", self.url)

    def git(self, path: Path, *args: str) -> str:
        result = repos.run_git(list(args), path, capture=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def sync(self, *, dry_run: bool = False) -> tuple[bool, str]:
        _, ok, reason = repos.clone_or_update_repo(
            self.url, self.root, ["master"], [], True, True, False, 30, dry_run
        )
        return ok, reason

    def test_secondary_forgejo_fast_forwards_without_switching_upstream(self) -> None:
        self.git(self.bare, "remote", "rename", "forgejo", "origin")
        self.git(
            self.bare, "remote", "set-url", "origin", "git@github.com:owner/repo.git"
        )
        self.git(self.bare, "fetch", "origin")
        self.git(
            self.bare,
            "worktree",
            "add",
            "-b",
            "master",
            str(self.trunk),
            "origin/master",
        )
        self.git(self.source, "commit", "--allow-empty", "-qm", "forgejo ahead")
        original = self.git(self.trunk, "rev-parse", "HEAD")
        _, ok, reason = repos.clone_or_update_repo(
            self.url, self.root, ["master"], [], True, False, False, 30
        )
        self.assertTrue(ok, reason)
        self.assertEqual(self.git(self.trunk, "rev-parse", "HEAD"), original)
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        self.assertEqual(
            self.git(self.trunk, "rev-parse", "HEAD"),
            self.git(self.source, "rev-parse", "HEAD"),
        )
        self.assertEqual(
            self.git(self.trunk, "rev-parse", "--abbrev-ref", "@{u}"), "origin/master"
        )
        self.git(self.trunk, "commit", "--allow-empty", "-qm", "local")
        before = self.git(self.trunk, "rev-parse", "HEAD")
        self.git(self.source, "commit", "--allow-empty", "-qm", "diverged")
        ok, reason = self.sync()
        self.assertFalse(ok)
        self.assertIn("forgejo/master", reason)
        self.assertEqual(self.git(self.trunk, "rev-parse", "HEAD"), before)

    def test_named_remote_and_retry_after_failed_origin_fetch(self) -> None:
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        self.assertEqual(self.git(self.bare, "remote"), "forgejo")
        self.assertEqual(
            self.git(self.trunk, "rev-parse", "--abbrev-ref", "@{u}"),
            "forgejo/master",
        )
        self.git(self.source, "commit", "--allow-empty", "-qm", "next")
        for spec in (
            "+refs/heads/master:refs/remotes/origin/master",
            repos.ALL_TAG_REFSPEC,
        ):
            self.git(self.bare, "config", "--add", "remote.origin.fetch", spec)
        before = (self.bare / "config").read_bytes()
        ok, reason = self.sync(dry_run=True)
        self.assertTrue(ok, reason)
        self.assertEqual((self.bare / "config").read_bytes(), before)
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        self.assertEqual(self.git(self.bare, "remote"), "forgejo")
        self.assertEqual(
            self.git(self.bare, "config", "--get-all", "remote.forgejo.fetch"),
            "+refs/heads/*:refs/remotes/forgejo/*",
        )
        self.assertEqual(
            self.git(self.trunk, "rev-parse", "HEAD"),
            self.git(self.source, "rev-parse", "HEAD"),
        )

    def test_wrong_named_remote_is_never_used(self) -> None:
        self.git(
            self.bare,
            "remote",
            "set-url",
            "forgejo",
            self.url.replace("owner", "other"),
        )
        before = (self.bare / "config").read_bytes()
        for dry_run in (True, False):
            ok, reason = self.sync(dry_run=dry_run)
            self.assertFalse(ok)
            self.assertIn("forgejo url mismatch", reason)
            self.assertEqual((self.bare / "config").read_bytes(), before)

    def test_switched_trunk_follows_its_forgejo_branch(self) -> None:
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        self.git(self.trunk, "switch", "-qc", "local")
        self.git(self.trunk, "config", "branch.local.remote", "forgejo")
        self.git(self.trunk, "config", "branch.local.merge", "refs/heads/topic")
        self.git(self.source, "switch", "-qc", "topic")
        self.git(self.source, "commit", "--allow-empty", "-qm", "topic")
        self.git(self.source, "switch", "-q", "master")
        self.git(self.source, "commit", "--allow-empty", "-qm", "next")
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        self.assertEqual(self.git(self.trunk, "branch", "--show-current"), "local")
        self.assertEqual(
            self.git(self.trunk, "rev-parse", "HEAD", "master"),
            self.git(self.source, "rev-parse", "topic", "master"),
        )

    def test_dev_default_preserves_unrelated_origin_configuration(self) -> None:
        self.git(self.source, "branch", "-m", "dev")
        self.git(
            self.bare,
            "config",
            "remote.origin.fetch",
            "+refs/heads/*:refs/remotes/backup/*",
        )
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        self.assertEqual(
            self.git(self.bare.parent / "dev", "rev-parse", "--abbrev-ref", "@{u}"),
            "forgejo/dev",
        )
        self.assertEqual(
            self.git(self.bare, "config", "--get-all", "remote.origin.fetch"),
            "+refs/heads/*:refs/remotes/backup/*",
        )

    def test_identical_dprint_link_can_become_tracked(self) -> None:
        config = self.root / "dprint/dprint.jsonc"
        config.parent.mkdir()
        config.write_text("{}")
        (self.source / ".gitignore").write_text("dprint.jsonc\nother\n")
        self.git(self.source, "add", ".gitignore")
        self.git(self.source, "commit", "-qm", "ignore local files")
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        link = self.trunk / "dprint.jsonc"
        self.assertEqual(link.readlink(), config)

        (self.source / link.name).symlink_to(config)
        (self.source / "other").write_text("incoming")
        self.git(self.source, "add", "-f", link.name, "other")
        self.git(self.source, "commit", "-qm", "track files")
        other = self.trunk / "other"
        other.write_text("local")
        ok, _ = self.sync()
        self.assertFalse(ok)
        self.assertEqual(link.readlink(), config)
        self.assertEqual(other.read_text(), "local")
        other.unlink()
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        self.assertEqual(link.readlink(), config)
        self.assertEqual(self.git(self.trunk, "ls-files", link.name), link.name)

    def test_divergence_does_not_stash_or_change_upstream(self) -> None:
        ok, reason = self.sync()
        self.assertTrue(ok, reason)
        self.git(self.trunk, "branch", "--unset-upstream")
        self.git(self.trunk, "commit", "--allow-empty", "-qm", "local")
        self.git(self.source, "commit", "--allow-empty", "-qm", "remote")
        scratch = self.trunk / "untracked"
        scratch.write_text("keep")
        before = (self.bare / "config").read_bytes()
        ok, _ = self.sync()
        self.assertFalse(ok)
        self.assertIn(
            "diverged", self.checkout_logger.warning.call_args.kwargs["reason"]
        )
        self.assertEqual((self.bare / "config").read_bytes(), before)
        self.assertEqual(scratch.read_text(), "keep")
        self.assertFalse((self.bare / "logs/refs/stash").exists())


def main() -> int:
    args = repos.parse_args(provider="forgejo")
    if args.command == "test":
        return run_tests(args.verbose)
    if args.command == "check":
        errors = [
            f"missing executable: {command}"
            for command in ("git", OAUTH_HELPER)
            if not shutil.which(command)
        ]
        print(
            "\n".join(errors) if errors else "OK",
            file=sys.stderr if errors else sys.stdout,
        )
        return int(bool(errors))
    try:
        urls = repository_urls(discovery_token())
    except Exception as exc:  # noqa: BLE001 - API failures can contain server data or credentials
        if isinstance(exc, CredentialError):
            message = str(exc)
        elif isinstance(exc, HTTPError):
            exc.close()
            message = f"Forgejo repository discovery failed (HTTP {exc.code})."
        else:
            message = "Forgejo repository discovery failed."
        print(message, file=sys.stderr)
        return 1

    repos.configure_logging()
    try:
        target = args.target_dir.expanduser()
        if not args.dry_run:
            target.mkdir(parents=True, exist_ok=True)

        def sync(url: str) -> tuple[str, bool, str]:
            return repos.clone_or_update_repo(
                url,
                target,
                None if args.all_branches else repos.parse_csv(args.branches),
                repos.parse_csv(args.tags),
                args.all_tags,
                args.worktrees,
                args.prune_worktrees,
                args.fetch_timeout,
                args.dry_run,
            )

        if not urls:
            return 0
        # Git LFS otherwise opens a private SSH master and prompts again inside Git.
        count = int(os.environ.get("GIT_CONFIG_COUNT", "0"))
        os.environ.update(
            {
                "GIT_CONFIG_COUNT": str(count + 1),
                f"GIT_CONFIG_KEY_{count}": "lfs.ssh.automultiplex",
                f"GIT_CONFIG_VALUE_{count}": "false",
            }
        )
        # Let OpenSSH establish its persistent connection before workers race to unlock the key.
        results = [sync(urls[0])]
        with concurrent.futures.ThreadPoolExecutor(
            max_workers=repos.detect_jobs(args.jobs)
        ) as executor:
            results.extend(executor.map(sync, urls[1:]))
        return int(any(not result[1] for result in results))
    except Exception as exc:  # noqa: BLE001 - report worker failures
        print(f"Forgejo sync failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
