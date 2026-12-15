"""Validate local agent sources against evaluated Home Manager skill links."""

import json
import os
import re
import runpy
import shutil
import subprocess
import tempfile
import unittest
from collections.abc import Iterator
from pathlib import Path

import tiktoken
import yaml


def shared_target(source: Path, target: str) -> Path:
    """Map installed shared paths to their canonical repository sources."""
    suffix = target.removeprefix("~/.agents/")
    if suffix.startswith("instructions/"):
        return source / suffix
    if suffix.startswith("skills/"):
        alias, rest = suffix.removeprefix("skills/").split("/", 1)
        catalog = json.loads((source / "skills.json").read_text())
        names = {short: name for name, short in catalog["aliases"].items()}
        return source / ".agents" / names[alias] / rest
    return source / ".agents" / suffix


def references(document: Path, source: Path) -> Iterator[Path]:
    """Find concrete shared file pointers and relative Markdown links."""
    text = document.read_text()
    for target in re.findall(r"~/.agents/[\w./-]+\.(?:md|json|py|sh)\b", text):
        yield shared_target(source, target)
    for target in re.findall(r"\[[^\]]*\]\(([^)]+)\)", text):
        if "://" not in target and not target.startswith(("#", "~", "/")):
            yield document.parent / target.split("#", 1)[0]


class AgentInstructions(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = Path(os.environ["AGENT_SOURCE"])
        cls.catalog = json.loads((cls.source / "skills.json").read_text())
        cls.names = cls.catalog["local"] + cls.catalog["workflow"]
        cls.links = json.loads(Path(os.environ["AGENT_LINKS"]).read_text())
        cls.descriptions = json.loads((cls.source / "descriptions.json").read_text())
        cls.encoding = tiktoken.encoding_for_model(cls.descriptions["model"])

    def test_trigger_contract_clauses(self) -> None:
        cases = json.loads(Path(os.environ["TRIGGER_CASES"]).read_text())
        for name, case in cases["skills"].items():
            with self.subTest(skill=name):
                text = self.descriptions["descriptions"][name]
                for pattern in case["required_patterns"]:
                    self.assertRegex(text, pattern)

    def test_description_token_budget(self) -> None:
        for name, text in self.descriptions["descriptions"].items():
            with self.subTest(skill=name):
                self.assertTrue(text.strip())
                self.assertLess(
                    len(self.encoding.encode(text)), self.descriptions["max_tokens"]
                )

    def test_push_requires_explicit_invocation(self) -> None:
        skill = self.source / ".agents/commit-and-push"
        frontmatter = yaml.safe_load(
            (skill / "SKILL.md").read_text().split("---", 2)[1]
        )
        codex = yaml.safe_load((skill / "agents/openai.yaml").read_text())
        self.assertIs(frontmatter["disable-model-invocation"], True)
        self.assertIs(codex["policy"]["allow_implicit_invocation"], False)

    def test_description_rewrite_preserves_metadata_and_body(self) -> None:
        rewrite = runpy.run_path(os.environ["DESCRIPTION_REWRITER"])["rewrite"]
        for value in ['"Original description"', ">\n  Original\n  description"]:
            with self.subTest(value=value):
                text = f"---\nname: sample\ndescription: {value}\nmetadata:\n  short-description: Keep this\ndisable-model-invocation: true\n---\n\n# Original body\n"
                updated = rewrite(text, {"sample": "Short description."})
                self.assertEqual(
                    yaml.safe_load(updated.split("---", 2)[1]),
                    {
                        **yaml.safe_load(text.split("---", 2)[1]),
                        "description": "Short description.",
                    },
                )
                self.assertEqual(updated.split("---", 2)[2], text.split("---", 2)[2])
                self.assertEqual(
                    rewrite(updated, {"sample": "Short description."}), updated
                )
                self.assertEqual(rewrite(text, {}), text)

    def test_installed_descriptions_match_catalog(self) -> None:
        for name, alias in self.catalog["aliases"].items():
            with self.subTest(skill=name):
                root = (
                    self.source / ".agents" / name
                    if name in self.names
                    else Path(self.links[f".codex/skills/{alias}"])
                )
                for path in root.rglob("SKILL.md"):
                    metadata = yaml.safe_load(path.read_text().split("---", 2)[1])
                    self.assertEqual(
                        metadata["description"],
                        self.descriptions["descriptions"][metadata["name"]],
                    )

    def test_catalog_names_are_unique(self) -> None:
        self.assertEqual(len(self.names), len(set(self.names)))

    def test_anthropic_skills_require_explicit_invocation(self) -> None:
        names = [
            alias
            for alias in self.catalog["aliases"].values()
            if alias.startswith("anthropic-")
        ]
        self.assertIn("anthropic-pdf", names)
        for alias in names:
            with self.subTest(skill=alias):
                root = Path(self.links[f".codex/skills/{alias}"])
                frontmatter = (root / "SKILL.md").read_text().split("---", 2)[1]
                self.assertIs(
                    yaml.safe_load(frontmatter)["disable-model-invocation"], True
                )
                self.assertTrue((root / "LICENSE.txt").is_file())
                self.assertTrue((root / "THIRD_PARTY_NOTICES.md").is_file())

    def test_openai_imports_require_explicit_invocation(self) -> None:
        for alias in (
            "openai-build-chatgpt-app",
            "openai-cli-creator",
            "openai-define-goal",
            "openai-supabase-postgres-best-practices",
        ):
            with self.subTest(skill=alias):
                root = Path(self.links[f".codex/skills/{alias}"])
                frontmatter = (root / "SKILL.md").read_text().split("---", 2)[1]
                self.assertIs(
                    yaml.safe_load(frontmatter)["disable-model-invocation"], True
                )
                ui = yaml.safe_load((root / "agents/openai.yaml").read_text())
                self.assertIs(ui["policy"]["allow_implicit_invocation"], False)
                self.assertTrue((root / "LICENSE.txt").is_file())
                for manifest in (".codex-plugin", ".mcp.json", "hooks.json"):
                    self.assertFalse((root / manifest).exists())

    def test_drawio_requires_explicit_invocation_without_tool_grants(self) -> None:
        root = Path(self.links[".codex/skills/drawio-skill"])
        metadata = yaml.safe_load((root / "SKILL.md").read_text().split("---", 2)[1])
        self.assertIs(metadata["disable-model-invocation"], True)
        self.assertNotIn("allowed-tools", metadata)
        self.assertNotIn("openclaw", metadata.get("metadata", {}))
        ui = yaml.safe_load((root / "agents/openai.yaml").read_text())
        self.assertIs(ui["policy"]["allow_implicit_invocation"], False)
        self.assertTrue((root / "data/LICENSE-APACHE-2.0.txt").is_file())

    def test_datacontract_imports_ship_only_opt_in_documents(self) -> None:
        for name in (
            "breaking-change-check",
            "contract-ci",
            "create-data-contract",
            "datacontract-cli",
            "datacontract-editor",
            "export-data-contract",
            "quality-rules",
            "test-data-contract",
        ):
            with self.subTest(skill=name):
                root = Path(self.links[f".codex/skills/{name}"])
                self.assertEqual(
                    {
                        p.relative_to(root).as_posix()
                        for p in root.rglob("*")
                        if p.is_file()
                    },
                    {"SKILL.md", "LICENSE.txt", "agents/openai.yaml"},
                )
                text = (root / "SKILL.md").read_text()
                metadata = yaml.safe_load(text.split("---", 2)[1])
                self.assertEqual(
                    set(metadata), {"name", "description", "disable-model-invocation"}
                )
                self.assertIs(metadata["disable-model-invocation"], True)
                self.assertIn("ctb-data-contracts", metadata["description"])
                ui = yaml.safe_load((root / "agents/openai.yaml").read_text())
                self.assertIs(ui["policy"]["allow_implicit_invocation"], False)
                self.assertIn("Entropy Data", (root / "LICENSE.txt").read_text())
                if name == "contract-ci":
                    self.assertIn("BASE_REF: ${{ github.base_ref }}", text)
                    self.assertEqual(text.count("${{ github.base_ref }}"), 1)
                    self.assertNotIn("datacontract-action@main", text)
                elif name == "datacontract-editor":
                    self.assertIn("-p 127.0.0.1:4173:4173", text)
                    self.assertNotIn("editor.datacontract.com/?data=", text)

    def test_aliases_are_short_unique_and_installed(self) -> None:
        aliases = self.catalog["aliases"]
        self.assertEqual(len(aliases), len(set(aliases.values())))
        for name, alias in aliases.items():
            with self.subTest(skill=name, alias=alias):
                self.assertRegex(alias, r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
                self.assertLessEqual(len(alias), len(name))
                target = Path(self.links[f".codex/skills/{alias}"])
                for client in ["copilot", "config/opencode", "agents"]:
                    self.assertEqual(
                        self.links[f".{client}/skills/{alias}"], str(target)
                    )
                # Local out-of-store sources are checked separately below.
                if name not in self.names:
                    self.assertTrue((target / "SKILL.md").is_file())
                    metadata = yaml.safe_load(
                        (target / "SKILL.md").read_text().split("---", 2)[1]
                    )
                    self.assertEqual(metadata["name"], alias)

    def test_managed_skill_frontmatter(self) -> None:
        for name in self.names:
            with self.subTest(skill=name):
                path = self.source / ".agents" / name / "SKILL.md"
                text = path.read_text()
                match = re.match(r"\A---\n(.*?)\n---(?:\n|$)", text, re.DOTALL)
                self.assertIsNotNone(match, f"Missing YAML frontmatter: {path}")
                metadata = yaml.safe_load(match[1])
                self.assertIsInstance(metadata, dict)
                self.assertEqual(metadata.get("name"), self.catalog["aliases"][name])
                self.assertRegex(name, r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
                self.assertLessEqual(len(name), 64)
                description = metadata.get("description")
                self.assertIsInstance(description, str)
                self.assertTrue(description.strip())

    def test_home_manager_links(self) -> None:
        for client in ["codex", "copilot", "config/opencode", "agents"]:
            for name in self.names:
                with self.subTest(client=client, skill=name):
                    alias = self.catalog["aliases"].get(name, name)
                    link = Path(self.links[f".{client}/skills/{alias}"])
                    self.assertTrue(link.is_symlink(), f"Not a symlink: {link}")
                    self.assertTrue(
                        link.readlink()
                        .as_posix()
                        .endswith(f"/dotfiles/agents/.agents/{name}"),
                        f"Wrong target: {link} -> {link.readlink()}",
                    )

    def test_instruction_and_workflow_references(self) -> None:
        documents = list((self.source / "instructions").rglob("*.md"))
        for name in self.catalog["workflow"]:
            documents.extend((self.source / ".agents" / name).rglob("*.md"))
        for document in documents:
            for target in references(document, self.source):
                with self.subTest(document=document, target=target):
                    self.assertTrue(target.is_file(), f"Missing reference: {target}")

    def test_forgejo_issue_templates(self) -> None:
        assets = self.source / ".agents/forgejo-tickets/assets"
        root = assets / "library"
        self.assertTrue(root.is_symlink())
        self.assertTrue(root.samefile(self.source.parents[1] / ".forgejo"))
        templates = root / "ISSUE_TEMPLATE"
        examples = root / "examples"
        guide = (root / "README.md").read_text()
        self.assertTrue((assets / "ticket.md").samefile(templates / "ticket.md"))
        self.assertEqual(
            {p.name for p in templates.glob("*.md")},
            {p.name for p in examples.glob("*.md")},
        )
        names = set()
        for path in templates.glob("*.md"):
            with self.subTest(template=path.name):
                text = path.read_text()
                self.assertTrue(text.startswith("---\n"))
                front, body = text.removeprefix("---\n").split("\n---\n", 1)
                metadata = yaml.safe_load(front)
                for field in ("name", "about"):
                    self.assertIsInstance(metadata[field], str)
                    self.assertTrue(metadata[field].strip())
                self.assertNotIn(metadata["name"], names)
                names.add(metadata["name"])
                visible = re.sub(r"<!--.*?-->", "", body, flags=re.DOTALL)
                self.assertEqual(
                    [line for line in visible.splitlines() if line.strip()],
                    ["## Doel", "## Acceptatiecriteria"],
                )
                self.assertIn(f"](ISSUE_TEMPLATE/{path.name})", guide)
                self.assertIn(f"](examples/{path.name})", guide)
                example = (examples / path.name).read_text()
                self.assertRegex(example, r"^# \S")
                self.assertNotIn("<!--", example)
                self.assertRegex(example, r"(?m)^## Doel\n\n[^#\s]")
                for section in ("Acceptatiecriteria", "Testen en verificatie"):
                    self.assertRegex(example, rf"(?m)^## {section}\n\n- \[ \] \S")

    def test_gitignore_skill_allowlist_example(self) -> None:
        source = self.source / ".agents/gitignore/SKILL.md"
        match = re.search(r"```gitignore\n(.*?)\n```", source.read_text(), re.DOTALL)
        self.assertIsNotNone(match)
        git = shutil.which("git")
        self.assertIsNotNone(git)
        env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        with tempfile.TemporaryDirectory(prefix="gitinclude-") as directory:
            root = Path(directory) / "repo with spaces"
            subprocess.run(  # noqa: S603
                [git, "init", "--quiet", "--initial-branch=master", str(root)],
                env=env,
                check=True,
                capture_output=True,
            )
            (root / ".gitignore").write_text(match[1] + "\n")
            allowed = [
                ".gitignore",
                "README.md",
                "Justfile",
                "flake.nix",
                "flake.lock",
                ".envrc",
                ".pre-commit-config.yaml",
                "pyproject.toml",
                "uv.lock",
                "src/example.py",
                "tests/test_example.py",
                "docs/adr/0001.md",
            ]
            ignored = [
                f"unlisted-{Path(directory).name}.py",
                "unlisted-dir/example.py",
                "var/data.sqlite",
                "src/.env",
                "src/.env.local",
                "src/.venv/private.py",
                "src/__pycache__/example.pyc",
            ]
            for name in allowed + ignored:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
            for name in allowed:
                result = subprocess.run(  # noqa: S603
                    [
                        git,
                        "-C",
                        str(root),
                        "check-ignore",
                        "--no-index",
                        "--quiet",
                        "--",
                        name,
                    ],
                    env=env,
                    text=True,
                    capture_output=True,
                    check=False,
                )
                self.assertEqual(result.returncode, 1, f"Unexpectedly ignored: {name}")
            for name in ignored:
                result = subprocess.run(  # noqa: S603
                    [
                        git,
                        "-C",
                        str(root),
                        "check-ignore",
                        "--no-index",
                        "--quiet",
                        "--",
                        name,
                    ],
                    env=env,
                    text=True,
                    capture_output=True,
                    check=False,
                )
                self.assertEqual(result.returncode, 0, f"Not ignored: {name}")

    def test_gitignore_generator_compatibility_and_direct_link(self) -> None:
        canonical = self.source / ".agents/gitignore/scripts/generate_gitignore.py"
        legacy = self.source.parent / "ndtk/.local/bin/generate_gitignore.py"
        installed = Path(self.links[".local/bin/generate_gitignore"])

        if legacy.parent.is_dir():
            self.assertTrue(legacy.is_symlink())
            self.assertEqual(legacy.resolve(), canonical.resolve())
            self.assertTrue(os.access(legacy, os.X_OK))
        self.assertTrue(installed.is_symlink())
        self.assertTrue(
            installed.readlink()
            .as_posix()
            .endswith(
                "/dotfiles/agents/.agents/gitignore/scripts/generate_gitignore.py"
            )
        )

    def test_shared_instructions_and_work_override(self) -> None:
        work_links = json.loads(Path(os.environ["WORK_AGENT_LINKS"]).read_text())
        self.assertNotEqual(self.links["AGENTS.md"], work_links["AGENTS.md"])
        for links in [self.links, work_links]:
            for entrypoint in [
                ".codex/AGENTS.md",
                ".copilot/copilot-instructions.md",
                ".config/opencode/AGENTS.md",
            ]:
                with self.subTest(entrypoint=entrypoint, source=links["AGENTS.md"]):
                    self.assertEqual(links[entrypoint], links["AGENTS.md"])
            self.assertTrue(
                Path(links[".agents/instructions"])
                .readlink()
                .as_posix()
                .endswith("/dotfiles/agents/instructions")
            )
            self.assertTrue(
                Path(links[".agents/audio-notify"])
                .readlink()
                .as_posix()
                .endswith("/dotfiles/agents/.agents/audio-notify")
            )
        base = self.source / "instructions" / "AGENTS.md"
        work = Path(work_links["AGENTS.md"])
        for document in [base, work]:
            self.assertIn("~/.agents/instructions/shared.md", document.read_text())
        self.assertIn(
            "~/.agents/instructions/code-navigation.md",
            (self.source / "instructions" / "shared.md").read_text(),
        )


if __name__ == "__main__":
    unittest.main()
