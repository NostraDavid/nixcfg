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
import shutil
import subprocess
import sys
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, Request, build_opener

sys.path.insert(0, str(Path.home() / ".local" / "bin"))
import _repos_github as repos

API = "https://forgejo.powerlan.empire/api/v1/user/repos"
WALLET = "kdewallet"
WALLET_FOLDER = "NDTK"
WALLET_ENTRY = "forgejo.powerlan.empire"


class CredentialError(Exception):
    pass


def discovery_token() -> str:
    if token := os.environ.get("FORGEJO_TOKEN"):
        return token

    hint = (
        f"Unlock KWallet '{WALLET}' in KWallet Manager and check the password entry "
        f"'{WALLET_ENTRY}' in folder '{WALLET_FOLDER}'."
    )
    try:
        result = subprocess.run(  # noqa: S603 - fixed arguments, no shell
            [  # noqa: S607 - resolve kwallet-query via PATH
                "kwallet-query",
                "--folder",
                WALLET_FOLDER,
                "--read-password",
                WALLET_ENTRY,
                WALLET,
            ],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            encoding="utf-8",
            check=False,
            timeout=60,
        )
    except FileNotFoundError:
        raise CredentialError(
            "KWallet is unavailable: kwallet-query was not found on PATH."
        ) from None
    except (OSError, subprocess.TimeoutExpired, UnicodeError):
        raise CredentialError(f"Could not read the Forgejo token. {hint}") from None

    if result.returncode != 0:
        raise CredentialError(f"Could not read the Forgejo token. {hint}")
    token = result.stdout.strip()
    if not token:
        raise CredentialError(f"The Forgejo token is missing or empty. {hint}")
    return token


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
            headers={"Authorization": f"token {token}", "Accept": "application/json"},
        )
        with opener.open(request, timeout=30) as response:
            records = json.load(response)
        if not isinstance(records, list):
            raise TypeError("Forgejo returned an invalid repository list")
        for record in records:
            url = record["ssh_url"]
            name = repos.repo_path_part(url)
            if (
                repos.url_host(url) != "forgejo.powerlan.empire"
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
    import unittest  # noqa: PLC0415 - used only by test
    from unittest import mock  # noqa: PLC0415 - used only by test
    from urllib.request import HTTPSHandler  # noqa: PLC0415 - used only by test

    class Tests(unittest.TestCase):
        def test_wallet_by_default(self) -> None:
            with (
                mock.patch.dict(os.environ, {}, clear=True),
                mock.patch.object(
                    subprocess,
                    "run",
                    return_value=subprocess.CompletedProcess(
                        [], 0, stdout="fixture-token\n"
                    ),
                ) as query,
            ):
                self.assertEqual(discovery_token(), "fixture-token")
            self.assertEqual(
                query.call_args.args[0],
                [
                    "kwallet-query",
                    "--folder",
                    "NDTK",
                    "--read-password",
                    "forgejo.powerlan.empire",
                    "kdewallet",
                ],
            )
            self.assertNotIn("env", query.call_args.kwargs)
            self.assertEqual(query.call_args.kwargs["stdout"], subprocess.PIPE)
            self.assertEqual(query.call_args.kwargs["stderr"], subprocess.DEVNULL)

        def test_wallet_failures(self) -> None:
            cases = (
                (FileNotFoundError("private diagnostic"), None, "kwallet-query"),
                (
                    subprocess.TimeoutExpired(
                        ["kwallet-query"], 60, output=b"private diagnostic"
                    ),
                    None,
                    "Could not read",
                ),
                (
                    None,
                    subprocess.CompletedProcess([], 1, stdout="private diagnostic"),
                    "Could not read",
                ),
                (
                    None,
                    subprocess.CompletedProcess([], 0, stdout="\n"),
                    "missing or empty",
                ),
            )
            for error, result, message in cases:
                stdout = io.StringIO()
                stderr = io.StringIO()
                with (
                    self.subTest(message=message),
                    mock.patch.dict(os.environ, {}, clear=True),
                    mock.patch.object(
                        subprocess, "run", side_effect=error, return_value=result
                    ),
                    mock.patch.object(shutil, "which", return_value="/test/git"),
                    mock.patch.object(sys, "argv", ["repos", "check"]),
                    contextlib.redirect_stdout(stdout),
                    contextlib.redirect_stderr(stderr),
                ):
                    self.assertEqual(main(), 1)
                    self.assertEqual(stdout.getvalue(), "")
                    self.assertIn(message, stderr.getvalue())
                    self.assertNotIn("private diagnostic", stderr.getvalue())

        def test_environment_override(self) -> None:
            with (
                mock.patch.dict(
                    os.environ, {"FORGEJO_TOKEN": "fixture-override"}, clear=True
                ),
                mock.patch.object(subprocess, "run") as query,
            ):
                self.assertEqual(discovery_token(), "fixture-override")
            query.assert_not_called()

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
                "token fixture-token",
            )

        def test_pagination(self) -> None:
            record = {
                "ssh_url": "ssh://forgejo@forgejo.powerlan.empire:2222/owner/repo.git"
            }
            pages = [io.BytesIO(json.dumps([record] * 50).encode()), io.BytesIO(b"[]")]
            with mock.patch(f"{__name__}.build_opener") as opener:
                request = opener.return_value.open
                request.side_effect = pages
                self.assertEqual(repository_urls("test"), [record["ssh_url"]])
                self.assertEqual(request.call_count, 2)

    result = unittest.TextTestRunner(verbosity=2 if verbose else 1).run(
        unittest.defaultTestLoader.loadTestsFromTestCase(Tests)
    )
    return 0 if result.wasSuccessful() else 1


def main() -> int:
    args = repos.parse_args(provider="forgejo")
    if args.command == "test":
        return run_tests(args.verbose)
    errors = []
    if args.command == "check" and not shutil.which("git"):
        errors.append("missing executable: git")
    try:
        token = discovery_token()
    except CredentialError as exc:
        errors.append(str(exc))
        token = ""
    if errors or args.command == "check":
        print(
            "\n".join(errors) if errors else "OK",
            file=sys.stderr if errors else sys.stdout,
        )
        return int(bool(errors))
    try:
        urls = repository_urls(token)
    except HTTPError as exc:
        exc.close()
        print(
            f"Forgejo repository discovery failed (HTTP {exc.code}).", file=sys.stderr
        )
        return 1
    except Exception:  # noqa: BLE001 - API failures can contain server data or credentials
        print("Forgejo repository discovery failed.", file=sys.stderr)
        return 1

    repos.configure_logging()
    try:
        target = args.target_dir.expanduser()
        if not args.dry_run:
            target.mkdir(parents=True, exist_ok=True)
        with concurrent.futures.ThreadPoolExecutor(
            max_workers=repos.detect_jobs(args.jobs)
        ) as executor:
            results = list(
                executor.map(
                    lambda url: repos.clone_or_update_repo(
                        url,
                        target,
                        None if args.all_branches else repos.parse_csv(args.branches),
                        repos.parse_csv(args.tags),
                        args.all_tags,
                        args.worktrees,
                        args.prune_worktrees,
                        args.fetch_timeout,
                        args.dry_run,
                    ),
                    urls,
                )
            )
        return int(any(not result[1] for result in results))
    except Exception as exc:  # noqa: BLE001 - report worker failures
        print(f"Forgejo sync failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
