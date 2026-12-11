#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# ///

from __future__ import annotations

import argparse
import shutil
import subprocess as sp
import sys
from dataclasses import dataclass
from pathlib import Path

DEV_ROOT = Path.home() / "dev"
USERS_ROOT = Path.home() / "users"
SEARCH_ROOTS = (DEV_ROOT, USERS_ROOT)
ALL_BRANCH_REFSPEC = "+refs/heads/*:refs/remotes/origin/*"
ALL_TAG_REFSPEC = "+refs/tags/*:refs/tags/*"
AUTO_FETCH_TIMEOUT_SECONDS = 10
BARE_REPO_DIR = "worktree.git"
RESERVED_WORKTREE_NAMES = {
    BARE_REPO_DIR,
    "branches",
    "tags",
    "checkouts",
}
NEW_WORKTREE_PREFIX = "+ New branch/worktree from"
PULL_REQUEST_TAG_MARKER = "-PR-"


@dataclass(frozen=True)
class WorktreeChoice:
    label: str
    path: Path
    kind: str
    ref: str
    can_create: bool


def sanitize_worktree_name(ref_name: str) -> str:
    return ref_name.strip().replace("/", "-")


def is_pull_request_tag(tag: str) -> bool:
    return PULL_REQUEST_TAG_MARKER in tag


def unique_worktree_name(name: str, occupied: set[str], prefix: str) -> str:
    candidate = name
    while candidate in occupied or candidate in RESERVED_WORKTREE_NAMES:
        candidate = f"{prefix}-{candidate}"
    return candidate


def trunk_branch_name(branches: list[str]) -> str:
    return "master" if "master" in branches else "main"


def branch_worktree_name(branch: str, trunk_branch: str) -> str:
    name = "trunk" if branch == trunk_branch else sanitize_worktree_name(branch)
    return unique_worktree_name(name, set(), "branch")


def run(
    args: list[str],
    *,
    input_text: str | None = None,
    timeout: float | None = None,
) -> sp.CompletedProcess[str]:
    # Arguments are passed without a shell; preserve the existing command boundary.
    return sp.run(  # noqa: S603
        args,
        input=input_text,
        check=False,
        text=True,
        capture_output=True,
        timeout=timeout,
    )


def require(command: str) -> None:
    if shutil.which(command) is None:
        print(f"{command} executable not found.", file=sys.stderr)
        raise SystemExit(1)


def discover_repos(dev_root: Path) -> list[tuple[str, Path]]:
    if not dev_root.is_dir():
        return []

    repos: list[tuple[str, Path]] = []
    for bare_dir in sorted(dev_root.glob(f"*/*/{BARE_REPO_DIR}")):
        if not bare_dir.is_dir():
            continue
        repo_root = bare_dir.parent
        label = str(repo_root.relative_to(dev_root))
        repos.append((label, repo_root))

    return repos


def discover_all_repos(search_roots: tuple[Path, ...]) -> list[tuple[str, Path]]:
    repos: list[tuple[str, Path]] = []
    seen: set[Path] = set()

    for root_index, root in enumerate(search_roots):
        for label, repo_root in discover_repos(root):
            if repo_root in seen:
                continue
            seen.add(repo_root)
            display_label = f"{root.name}/{label}" if root_index else label
            repos.append((display_label, repo_root))

    if not any(root.is_dir() for root in search_roots):
        roots = ", ".join(str(root) for root in search_roots)
        print(f"Development directories not found: {roots}", file=sys.stderr)
        raise SystemExit(1)

    return repos


def find_current_repo_root(
    repos: list[tuple[str, Path]],
    cwd: Path,
) -> Path | None:
    for _, repo_root in repos:
        if cwd == repo_root or cwd.is_relative_to(repo_root):
            return repo_root

    return None


def choose_with_fzf(
    labels: list[str],
    *,
    prompt: str,
    query: str = "",
) -> str | None:
    if not labels:
        return None

    args = ["fzf", "--select-1", "--exit-0", "--prompt", prompt]
    if query:
        args += ["--query", query]

    proc = run(args, input_text="\n".join(labels) + "\n")
    if proc.returncode != 0:
        return None

    selected = proc.stdout.strip()
    return selected or None


def prompt_for_worktree_name(base_branch: str) -> str | None:
    proc = run(
        [
            "fzf",
            "--disabled",
            "--print-query",
            "--bind",
            "enter:accept",
            "--prompt",
            "New branch/worktree name: ",
            "--header",
            f"Create from branch {base_branch}",
        ],
        input_text="Type a name, then press Enter\n",
    )
    if proc.returncode != 0:
        return None

    output = proc.stdout.splitlines()
    if not output:
        return None

    name = output[0].strip()
    return name or None


def list_branch_refs(bare_dir: Path) -> list[str]:
    proc = run(
        [
            "git",
            "--git-dir",
            str(bare_dir),
            "for-each-ref",
            "--format=%(refname:strip=3)",
            "refs/remotes/origin",
        ],
    )
    if proc.returncode != 0:
        return []

    return sorted(
        branch for branch in proc.stdout.splitlines() if branch and branch != "HEAD"
    )


def list_tag_refs(bare_dir: Path) -> list[str]:
    proc = run(
        [
            "git",
            "--git-dir",
            str(bare_dir),
            "for-each-ref",
            "--format=%(refname:strip=2)",
            "refs/tags",
        ],
    )
    if proc.returncode != 0:
        return []

    return sorted(tag for tag in proc.stdout.splitlines() if tag)


def fetch_remote_refs(bare_dir: Path) -> bool:
    try:
        proc = run(
            [
                "git",
                "--git-dir",
                str(bare_dir),
                "fetch",
                "--prune",
                "--prune-tags",
                "origin",
                ALL_BRANCH_REFSPEC,
                ALL_TAG_REFSPEC,
            ],
            timeout=AUTO_FETCH_TIMEOUT_SECONDS,
        )
    except sp.TimeoutExpired:
        return False
    return proc.returncode == 0


def worktree_label(path: Path, kind: str, ref: str) -> str:
    if kind == "branch":
        return f"{path.name}  [branch: {ref}]"
    if kind == "tag":
        return f"{path.name}  [tag: {ref}]"
    return f"{path.name}  [detached: {ref[:12]}]"


def list_registered_worktrees(bare_dir: Path) -> list[WorktreeChoice]:
    proc = run(
        [
            "git",
            "--git-dir",
            str(bare_dir),
            "worktree",
            "list",
            "--porcelain",
        ],
    )
    if proc.returncode != 0:
        return []

    choices: list[WorktreeChoice] = []
    entry: dict[str, str] = {}

    def append_entry() -> None:
        if "worktree" not in entry or "bare" in entry:
            return

        path = Path(entry["worktree"])
        if path.resolve() in {bare_dir.resolve(), bare_dir.parent.resolve()}:
            return
        if path.name in RESERVED_WORKTREE_NAMES:
            return
        if "branch" in entry:
            branch = entry["branch"].removeprefix("refs/heads/")
            choices.append(
                WorktreeChoice(
                    worktree_label(path, "branch", branch),
                    path,
                    "branch",
                    branch,
                    False,
                )
            )
            return

        head = entry.get("HEAD", "unknown")
        choices.append(
            WorktreeChoice(
                worktree_label(path, "detached", head),
                path,
                "detached",
                head,
                False,
            )
        )

    for line in [*proc.stdout.splitlines(), ""]:
        if not line:
            append_entry()
            entry = {}
            continue
        key, _, value = line.partition(" ")
        entry[key] = value

    return choices


def append_choice(
    choices: list[WorktreeChoice],
    seen_labels: set[str],
    choice: WorktreeChoice,
) -> None:
    if choice.label in seen_labels:
        return
    choices.append(choice)
    seen_labels.add(choice.label)


def worktree_aliases(choice: WorktreeChoice) -> set[str]:
    return {
        choice.label.strip("/"),
        Path(choice.label).name,
        sanitize_worktree_name(choice.label),
        choice.path.name,
        choice.ref.strip("/"),
        sanitize_worktree_name(choice.ref),
    }


def could_match_alias(
    repo_root: Path, choices: list[WorktreeChoice], alias: str
) -> bool:
    # Formatted labels can contain only the tail of a slash-separated ref.
    # Legacy checkouts and registered worktrees can use arbitrary paths.
    if (
        alias.endswith("]")
        or alias == repo_root.name
        or (repo_root / "branches").exists()
        or (repo_root / "tags").exists()
        or any(alias in worktree_aliases(choice) for choice in choices)
    ):
        return True

    name = sanitize_worktree_name(alias)
    if (repo_root / name).exists():
        return True
    if name in RESERVED_WORKTREE_NAMES and (repo_root / f"branch-{name}").exists():
        return True
    if alias in {"main", "master"} and (repo_root / "trunk").exists():
        return True

    # A tag collision can add any number of "tag-" prefixes.
    try:
        return any(
            path.name.casefold().startswith("tag-") for path in repo_root.iterdir()
        )
    except OSError:
        # A searchable directory can still have entries we aren't allowed to list.
        return True


# Keep the existing control flow and its error handling intact.
def list_worktrees(  # noqa: C901, PLR0912
    repo_root: Path, *, refresh_empty: bool = False, required_alias: str | None = None
) -> list[WorktreeChoice]:
    choices: list[WorktreeChoice] = []
    seen_labels: set[str] = set()

    bare_dir = repo_root / BARE_REPO_DIR
    if not bare_dir.is_dir():
        return choices

    for choice in list_registered_worktrees(bare_dir):
        if choice.kind == "detached" and is_pull_request_tag(choice.path.name):
            continue
        append_choice(choices, seen_labels, choice)

    if required_alias is not None and not could_match_alias(
        repo_root, choices, required_alias
    ):
        return []

    branch_refs = list_branch_refs(bare_dir)
    tag_refs = list_tag_refs(bare_dir)
    if not branch_refs and not tag_refs and refresh_empty:
        fetch_remote_refs(bare_dir)
        branch_refs = list_branch_refs(bare_dir)
        tag_refs = list_tag_refs(bare_dir)

    registered_branches = {choice.ref for choice in choices if choice.kind == "branch"}
    trunk_branch = trunk_branch_name(branch_refs)
    occupied_branch_names: set[str] = set()
    for branch in branch_refs:
        name = branch_worktree_name(branch, trunk_branch)
        occupied_branch_names.add(name)
        if branch in registered_branches:
            continue
        path = repo_root / name
        label = worktree_label(path, "branch", branch)
        append_choice(
            choices,
            seen_labels,
            WorktreeChoice(label, path, "branch", branch, True),
        )

    for tag in tag_refs:
        if is_pull_request_tag(tag):
            continue
        path = repo_root / unique_worktree_name(
            sanitize_worktree_name(tag), occupied_branch_names, "tag"
        )
        label = worktree_label(path, "tag", tag)
        append_choice(
            choices,
            seen_labels,
            WorktreeChoice(label, path, "tag", tag, True),
        )

    branches_root = repo_root / "branches"
    if branches_root.exists():
        for path in sorted(branches_root.rglob("*")):
            if path.is_dir() and (path / ".git").exists():
                raw_label = str(path.relative_to(branches_root))
                branch = "master" if raw_label == "master" else raw_label
                label = worktree_label(path, "branch", branch)
                append_choice(
                    choices,
                    seen_labels,
                    WorktreeChoice(label, path, "branch", branch, False),
                )

    tags_root = repo_root / "tags"
    if tags_root.exists():
        for path in sorted(tags_root.rglob("*")):
            if path.is_dir() and (path / ".git").exists():
                raw_label = str(path.relative_to(tags_root))
                if is_pull_request_tag(raw_label):
                    continue
                label = worktree_label(path, "tag", raw_label)
                append_choice(
                    choices,
                    seen_labels,
                    WorktreeChoice(label, path, "tag", raw_label, False),
                )

    tag_paths = {choice.path for choice in choices if choice.kind == "tag"}
    return [
        choice
        for choice in choices
        if choice.kind != "detached" or choice.path not in tag_paths
    ]


def find_active_worktree(
    worktrees: list[WorktreeChoice],
    cwd: Path,
) -> WorktreeChoice | None:
    existing_branches = [
        choice
        for choice in worktrees
        if choice.kind == "branch" and (choice.path / ".git").exists()
    ]
    cwd = cwd.resolve(strict=False)

    current = [
        choice
        for choice in existing_branches
        if cwd == choice.path or cwd.is_relative_to(choice.path)
    ]
    if current:
        return max(current, key=lambda choice: len(choice.path.parts))

    for choice in existing_branches:
        if choice.path.name == "trunk":
            return choice

    return None


def order_worktree_labels(
    worktrees: list[WorktreeChoice],
    new_worktree_label: str | None,
) -> list[str]:
    """Order labels for fzf's default bottom-up layout."""
    trunk_labels = [
        choice.label
        for choice in worktrees
        if choice.kind == "branch" and choice.path.name == "trunk"
    ]
    trunk_label_set = set(trunk_labels)
    other_labels = sorted(
        (choice.label for choice in worktrees if choice.label not in trunk_label_set),
        key=str.casefold,
        reverse=True,
    )

    labels = trunk_labels
    if new_worktree_label is not None:
        labels.append(new_worktree_label)
    labels.extend(other_labels)
    return labels


def local_branch_exists(bare_dir: Path, branch: str) -> bool:
    proc = run(
        [
            "git",
            "--git-dir",
            str(bare_dir),
            "show-ref",
            "--verify",
            "--quiet",
            f"refs/heads/{branch}",
        ],
    )
    return proc.returncode == 0


def remote_branch_exists(bare_dir: Path, branch: str) -> bool:
    proc = run(
        [
            "git",
            "--git-dir",
            str(bare_dir),
            "show-ref",
            "--verify",
            "--quiet",
            f"refs/remotes/origin/{branch}",
        ],
    )
    return proc.returncode == 0


def resolve_branch_name(bare_dir: Path, branch_label: str) -> str | None:
    candidates = [branch_label]
    if branch_label == "trunk":
        candidates.append("master")
    slash_candidate = branch_label.replace("-", "/")
    if slash_candidate != branch_label:
        candidates.append(slash_candidate)

    for branch in candidates:
        if local_branch_exists(bare_dir, branch) or remote_branch_exists(
            bare_dir, branch
        ):
            return branch
    return None


def set_branch_upstream(bare_dir: Path, target: Path, branch: str) -> bool:
    if not remote_branch_exists(bare_dir, branch):
        return True

    upstream_proc = run(
        [
            "git",
            "-C",
            str(target),
            "branch",
            "--set-upstream-to",
            f"origin/{branch}",
            branch,
        ],
    )
    if upstream_proc.returncode != 0:
        print(upstream_proc.stderr or upstream_proc.stdout, end="", file=sys.stderr)
    return upstream_proc.returncode == 0


# Keep the existing control flow and its error handling intact.
def ensure_worktree(  # noqa: C901, PLR0911
    repo_root: Path,
    choice: WorktreeChoice,
    *,
    dry_run: bool = False,
) -> bool:
    target = choice.path
    bare_dir = repo_root / BARE_REPO_DIR
    if (target / ".git").exists():
        if dry_run or choice.kind != "branch" or not bare_dir.exists():
            return True
        return set_branch_upstream(bare_dir, target, choice.ref)
    if target.exists():
        return False
    if not choice.can_create:
        return False

    if not bare_dir.exists():
        return False

    if dry_run:
        return True

    target.parent.mkdir(parents=True, exist_ok=True)
    if choice.kind == "branch":
        branch = choice.ref
        add_args = [
            "git",
            "--git-dir",
            str(bare_dir),
            "worktree",
            "add",
            str(target),
        ]
        if local_branch_exists(bare_dir, branch):
            add_args.append(branch)
        else:
            add_args += ["-b", branch, f"origin/{branch}"]
    else:
        add_args = [
            "git",
            "--git-dir",
            str(bare_dir),
            "worktree",
            "add",
            "--detach",
            str(target),
            choice.ref,
        ]

    add_proc = run(add_args)
    if add_proc.returncode != 0:
        print(add_proc.stderr or add_proc.stdout, end="", file=sys.stderr)
        return False

    if choice.kind != "branch":
        return True

    return set_branch_upstream(bare_dir, target, choice.ref)


# Keep the existing control flow and its error handling intact.
def create_worktree_from_branch(  # noqa: PLR0911
    repo_root: Path,
    base: WorktreeChoice,
    branch: str,
    *,
    dry_run: bool = False,
) -> Path | None:
    bare_dir = repo_root / BARE_REPO_DIR
    if not bare_dir.exists():
        print("Creating worktrees requires a worktree.git repository.", file=sys.stderr)
        return None

    branch = branch.strip()
    check_proc = run(
        [
            "git",
            "--git-dir",
            str(bare_dir),
            "check-ref-format",
            "--branch",
            branch,
        ]
    )
    if check_proc.returncode != 0:
        print(
            check_proc.stderr or f"Invalid branch name: {branch}\n",
            end="",
            file=sys.stderr,
        )
        return None

    if local_branch_exists(bare_dir, branch) or remote_branch_exists(bare_dir, branch):
        print(f"Branch already exists: {branch}", file=sys.stderr)
        return None

    trunk_branch = trunk_branch_name(list_branch_refs(bare_dir))
    target = repo_root / branch_worktree_name(branch, trunk_branch)
    if target.exists():
        print(f"Worktree path already exists: {target}", file=sys.stderr)
        return None

    base_head_proc = run(["git", "-C", str(base.path), "rev-parse", "--verify", "HEAD"])
    if base_head_proc.returncode != 0:
        print(base_head_proc.stderr or base_head_proc.stdout, end="", file=sys.stderr)
        return None

    base_head = base_head_proc.stdout.strip()
    if dry_run:
        return target

    add_proc = run(
        [
            "git",
            "--git-dir",
            str(bare_dir),
            "worktree",
            "add",
            "-b",
            branch,
            str(target),
            base_head,
        ]
    )
    if add_proc.returncode != 0:
        print(add_proc.stderr or add_proc.stdout, end="", file=sys.stderr)
        return None

    return target


# Keep the existing control flow and its error handling intact.
def resolve_worktree_query(  # noqa: C901
    repos: list[tuple[str, Path]],
    query: str,
    cwd: Path,
) -> Path | None:
    worktree_query = query.strip().strip("/")
    if not worktree_query:
        return None

    worktree_cache: dict[Path, list[WorktreeChoice]] = {}

    def repo_worktrees(repo_root: Path) -> list[WorktreeChoice]:
        if repo_root not in worktree_cache:
            worktree_cache[repo_root] = list_worktrees(repo_root)
        return worktree_cache[repo_root]

    def repo_matches(repo_root: Path, *, prefilter: bool = False) -> list[Path]:
        if prefilter and repo_root not in worktree_cache:
            worktree_cache[repo_root] = list_worktrees(
                repo_root, required_alias=worktree_query
            )
        return [
            choice.path
            for choice in repo_worktrees(repo_root)
            if worktree_query in worktree_aliases(choice) and choice.path.exists()
        ]

    preferred_repo = find_current_repo_root(repos, cwd)
    if preferred_repo is not None:
        matches = repo_matches(preferred_repo)
        if len(matches) == 1:
            return matches[0]

    # A repo query only needs worktree lookups for matching repositories. If no
    # repo label matches, retain the global scan because the query may be a
    # worktree or ref alias instead.
    terms = [term.casefold() for term in worktree_query.split() if term]
    matching_repos = [
        (label, repo_root)
        for label, repo_root in repos
        if terms and all(term in label.casefold() for term in terms)
    ]
    if len(matching_repos) > 1 and terms:
        namespace_matches = [
            (label, repo_root)
            for label, repo_root in matching_repos
            if Path(label).parts and Path(label).parts[0].casefold() == terms[0]
        ]
        if len(namespace_matches) == 1:
            matching_repos = namespace_matches

    if len(matching_repos) == 1:
        _, repo_root = matching_repos[0]
        trunk_matches = {
            choice.path
            for choice in repo_worktrees(repo_root)
            if choice.kind == "branch"
            and choice.path.name == "trunk"
            and choice.path.exists()
        }
        if len(trunk_matches) == 1:
            return next(iter(trunk_matches))
        return None

    matches: list[Path] = []
    seen: set[Path] = set()
    for _, repo_root in matching_repos or repos:
        for path in repo_matches(repo_root, prefilter=True):
            if path in seen:
                continue
            seen.add(path)
            matches.append(path)

    if len(matches) == 1:
        return matches[0]

    return None


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Select a repo worktree and print its path."
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Select and validate a target without creating or updating worktrees.",
    )
    parser.add_argument(
        "--project",
        action="store_true",
        help="Select the repository directory without selecting a worktree.",
    )
    parser.add_argument("query", nargs="*", help="Initial fzf query for the repo.")
    return parser.parse_args()


# Keep the existing control flow and its error handling intact.
def main() -> int:  # noqa: C901, PLR0911
    args = parse_args()
    require("fzf")
    require("git")

    repos = discover_all_repos(SEARCH_ROOTS)
    if args.project:
        query = " ".join(args.query).casefold()
        matches = [
            (label, root)
            for label, root in repos
            if query and query in label.casefold()
        ]
        if len(matches) == 1:
            print(matches[0][1])
            return 0
        repo_by_label = dict(repos)
        label = choose_with_fzf(
            list(repo_by_label), prompt="Select repo: ", query=" ".join(args.query)
        )
        if label is None:
            print("No repository selected.", file=sys.stderr)
            return 1
        print(repo_by_label[label])
        return 0
    direct_match = resolve_worktree_query(repos, " ".join(args.query), Path.cwd())
    if direct_match is not None:
        print(direct_match)
        return 0

    repo_by_label = dict(repos)
    repo_label = choose_with_fzf(
        list(repo_by_label),
        prompt="Select repo: ",
        query=" ".join(args.query),
    )
    if repo_label is None:
        print("No repository selected.", file=sys.stderr)
        return 1

    repo_root = repo_by_label[repo_label]
    worktrees = list_worktrees(repo_root, refresh_empty=not args.dry_run)
    if not worktrees:
        print(f"No worktrees found for {repo_label}.", file=sys.stderr)
        return 1

    worktree_by_label = {choice.label: choice for choice in worktrees}
    active_worktree = find_active_worktree(worktrees, Path.cwd())
    new_worktree_label = None
    if active_worktree is not None and (repo_root / BARE_REPO_DIR).exists():
        new_worktree_label = f"{NEW_WORKTREE_PREFIX} {active_worktree.ref}"
    worktree_labels = order_worktree_labels(worktrees, new_worktree_label)

    worktree_label = choose_with_fzf(
        worktree_labels,
        prompt="Select worktree: ",
    )
    if worktree_label is None:
        print("No worktree selected.", file=sys.stderr)
        return 1

    if new_worktree_label is not None and worktree_label == new_worktree_label:
        assert active_worktree is not None
        branch = prompt_for_worktree_name(active_worktree.ref)
        if branch is None:
            print("No branch/worktree name entered.", file=sys.stderr)
            return 1

        target = create_worktree_from_branch(
            repo_root,
            active_worktree,
            branch,
            dry_run=args.dry_run,
        )
        if target is None:
            return 1

        print(target)
        return 0

    choice = worktree_by_label[worktree_label]
    if not ensure_worktree(repo_root, choice, dry_run=args.dry_run):
        print(f"Worktree does not exist: {choice.path}", file=sys.stderr)
        return 1

    print(choice.path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
