"""Exercise the shared ticket library and fj against a disposable Forgejo."""

import base64
import http.client
import json
import os
import pwd
import re
import secrets
import shutil
import socket
import subprocess
import tempfile
import time
import unittest
from html.parser import HTMLParser
from pathlib import Path

import yaml

HOST = "127.0.0.1"
NATIVE = "/repos/tester/native"
PLAIN = "/repos/tester/plain"


class Rendered(HTMLParser):
    """Keep the rendered headings, visible text and checkbox states."""

    def __init__(self, html: str) -> None:
        super().__init__()
        self.headings: list[tuple[str, str]] = []
        self.boxes: list[bool] = []
        self.text = ""
        self.start = 0
        self.feed(html)
        self.close()

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag in {"h1", "h2"}:
            self.start = len(self.text)
        attributes = dict(attrs)
        if (
            tag == "input"
            and attributes.get("type") == "checkbox"
            and "hidden" not in attributes
        ):
            self.boxes.append("checked" in attributes)

    def handle_endtag(self, tag: str) -> None:
        if tag in {"h1", "h2"}:
            self.headings.append((tag, self.text[self.start :].strip()))

    def handle_data(self, data: str) -> None:
        self.text += data


class ForgejoTickets(unittest.TestCase):
    @classmethod
    def command(cls, *args: str, stdin: str = "") -> str:
        result = subprocess.run(  # noqa: S603
            args,
            cwd=cls.work,
            env=cls.env,
            input=stdin,
            text=True,
            capture_output=True,
            timeout=30,
            check=False,
        )
        if result.returncode:
            raise RuntimeError(f"{Path(args[0]).name} failed: {result.stderr[:600]}")
        # fj prints creation confirmations to stderr. Keep raw tokens separate.
        return result.stdout + result.stderr if args[0] == "fj" else result.stdout

    @classmethod
    def api(
        cls, path: str, data: dict | None = None, method: str | None = None
    ) -> dict | list | str | None:
        # Never follow redirects, use a configured remote or forward credentials.
        conn = http.client.HTTPConnection(HOST, cls.port, timeout=15)
        try:
            conn.request(
                method or ("GET" if data is None else "POST"),
                "/api/v1" + path,
                json.dumps(data) if data is not None else None,
                {
                    "Authorization": f"token {cls.token}",
                    "Content-Type": "application/json",
                },
            )
            response = conn.getresponse()
            body = response.read().decode()
            if not 200 <= response.status < 300:
                raise RuntimeError(f"{path}: HTTP {response.status} {response.reason}")
            return body if path == "/markdown" else json.loads(body or "null")
        finally:
            conn.close()

    @classmethod
    def create_token(cls, server: list[str], name: str, scopes: str) -> str:
        return cls.command(
            *server,
            "admin",
            "user",
            "generate-access-token",
            "--username",
            "tester",
            "--token-name",
            name,
            "--scopes",
            scopes,
            "--raw",
        ).strip()

    @classmethod
    def setUpClass(cls) -> None:
        cls.library = Path(os.environ["TICKET_LIBRARY"])
        cls.templates = sorted((cls.library / "ISSUE_TEMPLATE").glob("*.md"))
        examples = sorted((cls.library / "examples").glob("*.md"))
        for path in cls.templates + examples:
            if path.parent.is_symlink() or path.is_symlink() or not path.is_file():
                raise ValueError(f"Expected a regular file: {path}")
        if not cls.templates or [p.name for p in cls.templates] != [
            p.name for p in examples
        ]:
            raise ValueError("Expected a non-empty set of template/example pairs")

        cls.work = Path(cls.enterClassContext(tempfile.TemporaryDirectory()))
        cls.env = {
            "PATH": os.environ["PATH"],
            "SSL_CERT_FILE": os.environ["SSL_CERT_FILE"],
            "HOME": str(cls.work),
            "TMPDIR": str(cls.work),
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_TERMINAL_PROMPT": "0",
            "LANG": "C.UTF-8",
        }
        with socket.socket() as sock:
            sock.bind((HOST, 0))
            cls.port = sock.getsockname()[1]
        cls.origin = f"http://{HOST}:{cls.port}"
        config = cls.work / "app.ini"
        config.write_text(f"""RUN_USER = {pwd.getpwuid(os.getuid()).pw_name}
RUN_MODE = prod
[database]
DB_TYPE = sqlite3
PATH = {cls.work}/db.sqlite
[repository]
ROOT = {cls.work}/repos
DEFAULT_BRANCH = master
[server]
APP_DATA_PATH = {cls.work}/data
HTTP_ADDR = {HOST}
HTTP_PORT = {cls.port}
ROOT_URL = {cls.origin}/
DISABLE_SSH = true
OFFLINE_MODE = true
[security]
INSTALL_LOCK = true
SECRET_KEY = {secrets.token_hex(32)}
INTERNAL_TOKEN = {secrets.token_hex(64)}
[service]
DISABLE_REGISTRATION = true
[actions]
ENABLED = false
[federation]
ENABLED = false
[cron]
ENABLED = false
[mailer]
ENABLED = false
[picture]
DISABLE_GRAVATAR = true
ENABLE_FEDERATED_AVATAR = false
[log]
LEVEL = Error
""")
        server = [os.environ["TEST_FORGEJO"], "-w", str(cls.work), "-c", str(config)]
        cls.command(*server, "migrate")
        for user in ("tester", "helper"):
            cls.command(
                *server,
                "admin",
                "user",
                "create",
                "--username",
                user,
                "--email",
                f"{user}@example.invalid",
                "--random-password",
                "--must-change-password=false",
            )
        cls.token = cls.create_token(
            server,
            "fixtures",
            "write:repository,write:issue,write:user,read:organization,write:misc",
        )
        cli_token = cls.create_token(
            server, "fj", "read:repository,write:issue,read:user"
        )
        cls.server = subprocess.Popen(  # noqa: S603
            [*server, "web"],
            cwd=cls.work,
            env=cls.env,
        )
        cls.addClassCleanup(cls.stop_server)
        for _ in range(300):
            if cls.server.poll() is not None:
                raise RuntimeError("Forgejo exited during startup")
            try:
                cls.api("/version")
                break
            except ConnectionRefusedError:
                time.sleep(0.1)
        else:
            raise TimeoutError("Forgejo did not become ready")
        cls.command("fj", "auth", "add-token", "-H", cls.origin, stdin=cli_token)
        cls.create_repo(
            "native",
            {
                f".forgejo/ISSUE_TEMPLATE/{p.name}": p.read_bytes()
                for p in cls.templates
            },
        )
        cls.create_repo("plain", {"README.md": b"# No templates\n"})

    @classmethod
    def create_repo(cls, name: str, files: dict[str, bytes]) -> None:
        cls.api("/user/repos", {"name": name, "default_branch": "master"})
        # Forgejo 15 installs per-repo hooks and 17 shares them in data/home.
        # The Nix sandbox has no /usr/bin/env. Keep the generated hooks enabled.
        env = shutil.which("env")
        if not env:
            raise RuntimeError("Missing coreutils env")
        for hook in cls.work.glob("**/hooks/**/*"):
            if not hook.is_file() or hook.is_symlink():
                continue
            script = hook.read_bytes()
            if script.startswith(b"#!/usr/bin/env "):
                hook.write_bytes(script.replace(b"/usr/bin/env", os.fsencode(env), 1))
        cls.api(
            f"/repos/tester/{name}/contents",
            {
                "message": "Seed test repository",
                "files": [
                    {
                        "operation": "create",
                        "path": path,
                        "content": base64.b64encode(content).decode(),
                    }
                    for path, content in files.items()
                ],
            },
        )

    @classmethod
    def stop_server(cls) -> None:
        cls.server.terminate()
        try:
            cls.server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            cls.server.kill()
            cls.server.wait()

    def render(self, markdown: str) -> Rendered:
        return Rendered(
            self.api(
                "/markdown",
                {"Text": markdown, "Mode": "gfm", "Context": "tester/native"},
            )
        )

    def check_rendering(self, path: Path, template: dict) -> tuple[str, str]:
        prefix, front, content = path.read_text().split("---\n", 2)
        self.assertEqual(prefix, "")
        metadata = yaml.safe_load(front)
        for field in ("name", "about"):
            self.assertTrue(metadata[field].strip())
            self.assertEqual(template[field], metadata[field])
        self.assertEqual(template["content"].strip(), content.strip())
        self.assertTrue(
            any(c.strip() for c in re.findall(r"<!--(.*?)-->", content, re.DOTALL))
        )
        empty = self.render(template["content"])
        self.assertEqual(empty.headings, [("h2", "Doel"), ("h2", "Acceptatiecriteria")])
        self.assertEqual(empty.text.split(), ["Doel", "Acceptatiecriteria"])
        self.assertFalse(empty.boxes)

        example = (self.library / "examples" / path.name).read_text()
        title, body = example.split("\n", 1)
        self.assertTrue(title.startswith("# "))
        title = title.removeprefix("# ").strip()
        rendered = self.render(example)
        self.assertEqual(rendered.headings[0], ("h1", title))
        for heading in ("Doel", "Acceptatiecriteria", "Testen en verificatie"):
            self.assertIn(("h2", heading), rendered.headings)
        boxes = re.findall(r"^\s*- \[([ xX])\] ", body, re.MULTILINE)
        self.assertTrue(boxes)
        self.assertEqual(rendered.boxes, [x != " " for x in boxes])
        return title, body.strip()

    def branches(self, repo: str) -> dict[str, str]:
        return {b["name"]: b["commit"]["id"] for b in self.api(repo + "/branches")}

    def test_templates_and_shared_fallback(self) -> None:
        before = {repo: self.branches(repo) for repo in (NATIVE, PLAIN)}
        tree = self.api(PLAIN + "/git/trees/master?recursive=true")
        self.assertFalse(tree["truncated"])
        self.assertEqual([f["path"] for f in tree["tree"]], ["README.md"])
        self.assertFalse(self.api(PLAIN + "/issue_templates"))
        self.assertTrue(self.api(PLAIN + "/issue_config")["blank_issues_enabled"])
        templates = self.api(NATIVE + "/issue_templates")
        by_name = {Path(t["file_name"]).name: t for t in templates}
        self.assertEqual(len(by_name), len(templates))
        self.assertEqual(set(by_name), {p.name for p in self.templates})
        listing = self.command(
            "fj", "issue", "templates", "-r", self.origin + "/tester/native"
        )
        body_file = self.work / "ticket.md"
        for path in self.templates:
            with self.subTest(template=path.name):
                self.assertIn(path.stem, listing)
                title, body = self.check_rendering(path, by_name[path.name])
                body_file.write_text(body)
                for repo, options in (
                    (NATIVE, ["--template", path.stem]),
                    (PLAIN, ["--no-template"]),
                ):
                    url = self.origin + repo.removeprefix("/repos")
                    output = self.command(
                        "fj",
                        "issue",
                        "create",
                        "-r",
                        url,
                        *options,
                        "--body-file",
                        str(body_file),
                        "--",
                        title,
                    )
                    number = re.search(r"#(\d+)", output)
                    self.assertIsNotNone(number, output)
                    saved = self.api(f"{repo}/issues/{number[1]}")
                    self.assertEqual((saved["title"], saved["body"]), (title, body))
        for repo, branches in before.items():
            self.assertEqual(self.branches(repo), branches)
            self.assertEqual(self.api(repo)["default_branch"], "master")
        print(
            f"Checked {len(self.templates)} templates with and without native templates"
        )

    def test_sidebar_and_text_updates(self) -> None:
        self.api(PLAIN + "/collaborators/helper", {"permission": "write"}, "PUT")
        self.api(PLAIN + "/tags", {"tag_name": "v1", "target": "master"})
        label = self.api(
            PLAIN + "/labels", {"name": "type/onderhoud", "color": "#2563eb"}
        )
        self.api(PLAIN + "/labels", {"name": "origin/ai", "color": "#008080"})
        milestone = self.api(PLAIN + "/milestones", {"title": "Winter"})
        first = self.api(
            PLAIN + "/issues",
            {
                "title": "Controleer de import",
                "body": "- [x] Invoer bekend",
                "assignees": ["helper"],
                "labels": [label["id"]],
            },
        )
        blocker = self.api(PLAIN + "/issues", {"title": "Lever de invoer"})
        path = f"{PLAIN}/issues/{first['number']}"
        url = self.origin + "/tester/plain#"
        issue = url + str(first["number"])
        other = url + str(blocker["number"])
        self.command("fj", "issue", "edit", issue, "labels", "--add", "origin/ai")
        self.command("fj", "issue", "edit", issue, "milestone", str(milestone["id"]))
        self.command("fj", "issue", "assign", issue, "tester")
        self.command("fj", "issue", "depend", "add", issue, other)
        self.assertIn("origin/ai", self.command("fj", "issue", "view", issue))
        self.assertIn("helper", self.command("fj", "issue", "view", issue, "assignees"))
        self.assertIn(
            blocker["title"], self.command("fj", "issue", "depend", "list", issue)
        )
        self.assertIn(
            first["title"], self.command("fj", "issue", "block", "list", other)
        )

        def check_links(saved: dict) -> None:
            self.assertEqual(
                {x["name"] for x in saved["labels"]}, {"type/onderhoud", "origin/ai"}
            )
            self.assertEqual(
                {x["login"] for x in saved["assignees"]}, {"tester", "helper"}
            )
            self.assertEqual(saved["milestone"]["id"], milestone["id"])
            self.assertEqual(
                [x["number"] for x in self.api(path + "/dependencies")],
                [blocker["number"]],
            )

        current = self.api(path)
        check_links(current)
        for ref, date, end in (
            ("master", "2031-02-03T14:15:16+02:00", "2031-02-03T21:59:59Z"),
            ("refs/heads/master", "2031-02-04T00:00:00+01:00", "2031-02-04T22:59:59Z"),
            ("v1", "2031-07-03T12:34:56Z", "2031-07-03T23:59:59Z"),
            ("refs/tags/v1", "2031-07-04T00:00:00+02:00", "2031-07-04T21:59:59Z"),
        ):
            self.api(path, {"ref": ref}, "PATCH")
            updated = self.api(path)
            self.assertEqual(updated["ref"], ref)
            self.assertEqual(updated["due_date"], current["due_date"])
            self.api(path, {"due_date": date}, "PATCH")
            current = self.api(path)
            self.assertEqual((current["ref"], current["due_date"]), (ref, end))
            check_links(current)
            for key in ("title", "body", "state"):
                self.assertEqual(current[key], first[key])

        self.command("fj", "issue", "edit", issue, "body", "--", "Bijgewerkt")
        self.command("fj", "issue", "edit", issue, "title", "--", "Nieuwe titel")
        saved = self.api(path)
        self.assertEqual(
            (saved["title"], saved["body"]), ("Nieuwe titel", "Bijgewerkt")
        )
        for key in ("ref", "due_date", "state"):
            self.assertEqual(saved[key], current[key])
        check_links(saved)


if __name__ == "__main__":
    unittest.main()
