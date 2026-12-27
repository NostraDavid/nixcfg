# NDTK

NDTK means NostraDavid's Toolkit. It groups personal commands and their
configuration.

- `.local/bin/` contains commands linked into `~/.local/bin/` by Home Manager.
- `.config/ndtk/` contains the curated Git repository list and an Azure
  configuration example. Home Manager links both into `~/.config/ndtk/`.
- `tests/` checks the commands without contacting remote services.

`generate_gitignore generate --directory REPOSITORY --dry-run` previews a root
allowlist-style `.gitignore`. Review the output before writing; its source and
policy live in `dotfiles/agents/.agents/gitignore/`.

`program | clip` copies standard input to the clipboard on macOS, Wayland, and
X11, using `pbcopy`, `wl-copy`, or `xclip -selection clipboard` respectively.
Linux requires a graphical session and its corresponding clipboard command.

`save_cloned_repos save SEARCH_DIR` writes an inventory to
`SEARCH_DIR/repos.dat`. Use `--output` to select another destination and
`--dry-run` to print without writing. `find-uncommitted scan SEARCH_DIR` scans
repositories. `restore_repos restore TARGET_DIR` restores the configured
inventory.

`repos github clone [TARGET_DIR]` synchronizes personal and organization GitHub
repositories. `repos forgejo clone [TARGET_DIR]` synchronizes repositories
listed by the Forgejo user API. `repos azure clone --root TARGET_DIR`
synchronizes Azure DevOps repositories. All default to `~/dev`. Run
`repos PROVIDER --help` to list commands and `repos PROVIDER COMMAND --help` for
command options.

`repos forgejo clone` opens your browser to authorize repository discovery on
the personal Forgejo host from `infra/workstations/dotfiles/client_ids` using
`git-credential-oauth`. No client registration is needed while Forgejo's
built-in Git OAuth client is enabled (the default). Browser consent grants the
token your full Forgejo account permissions. The command holds the access token
only in memory for repository discovery, then discards it. Git clone and fetch
still use SSH. `--dry-run` still opens the browser for discovery, but does not
clone, fetch, or write repositories.

Empty Forgejo repositories get an initial commit on `master` with an empty
`README.md` during the first non-dry-run sync.

Until your next normal Nix activation, run this from the Nix configuration
checkout to put the helper on `PATH`:

```sh
nix shell .#unstable.git-credential-oauth -c repos forgejo clone
```

`repos forgejo check` verifies that Git and the helper are on `PATH` without
opening a browser or contacting Forgejo.

`repos PROVIDER` without a command shows help and does not synchronize anything.
Every provider supports `--help`, `check` for local readiness, and `test` for
network-free regression tests. Azure's `check` validates configuration and Git
availability without testing the token against Azure.

GitHub and Forgejo repositories with the same owner and name share a local
repository, ignoring case. The first provider supplies `origin` and its worktree
upstream. The other provider adds a `github` or `forgejo` remote and fetches it.
With GitHub as `origin`, `repos forgejo clone` also fast-forwards an existing
`trunk` on `master` or `main` from the matching Forgejo branch. Divergence
reports an error for that repository. Topic branches, upstream settings and push
URLs stay unchanged. No commits are pushed between providers. Use
`--no-worktrees` to fetch only. Check that matching names refer to the same
project before syncing both providers.

If an existing repository has no URL for `origin`, the sync uses its `forgejo`
or `github` remote when the host, owner and repository name match the requested
provider and project. Worktrees then follow that remote. After a successful
fetch, the sync removes the leftover branch and tag fetch rules from a failed
default sync only if they are the entire local `origin` configuration.

The Bash shortcut `forgejo auth login` passes the personal Forgejo host to `fj`.
Browser login still requires a registered OAuth client for that host. `fj`
stores login credentials in a plaintext JSON file, not in KWallet.
`repos forgejo clone` does not use or require an `fj` login.

Azure clones new repositories across all selected projects before updating
existing repositories. Projects share four workers by default. Use `--workers`
to change this. Clone option names must be written in full. Azure logs have no
timestamp and use color in a terminal.

A transient Git failure retries only the affected command. If repositories still
fail, the summary prints a command to retry just those repositories with the
original options. You can also select them yourself. The following examples use
exact, case-insensitive names.

```sh
repos azure clone --repo Team/API
repos azure clone --project Team --repo API --repo Web
repos azure clone --repo Team/API --repo 'Other Team/Web'
```

Running `repos azure clone` without a filter still syncs all repositories.

On both new and existing clones, `repos azure clone` sets a missing upstream for
each local branch with a matching branch fetched from `origin`. This also works
with `--no-worktrees` and for branches outside the default worktree filter, so
`git pull` works after `wt switch feature/topic`. Existing upstreams are
preserved.

When `trunk/` is on a feature branch, `repos azure clone`, `repos github clone`,
`repos forgejo clone` and `repos local update` keep it checked out. They
fast-forward the feature branch from its configured branch on the selected
remote or its same-named branch there, even when the worktree filter excludes
it. A local-only branch stays untouched. The usual trunk branch (`master`,
otherwise `main`) advances independently, in its own worktree if it has one. A
detached HEAD stays fixed. Diverged branches require manual resolution. The
updater checks for divergence before stashing local changes.

Azure Git operations do not prompt for credentials or SSH host verification. Set
up SSH host trust and a usable key before running the command, or use `--http`
to prefer HTTPS with the configured token.

Transient SSH failures retry with exponential pauses starting at 1 second,
without a backoff cap, plus up to 1 second of jitter. Each Git operation has a
120-second retry budget; this does not interrupt a running Git command, which
retains its own timeout. Authentication failures are not retried.

Azure Git operations, including worktree creation, allow 300 seconds each by
default. Azure API requests retain a separate 15-second timeout. Increase the
clone and fetch limits for large repositories with
`repos azure clone --clone-timeout 900 --fetch-timeout 900`. A timed-out
repository is reported as a failure while the other repositories continue. An
incomplete new clone is removed so that the next run can retry it.

Use `repos local update --project SEARCH_DIR` to update repositories already on
disk, or add `--dry-run` to preview the updates. `repos local check` verifies
the local setup.

To add a provider, add an executable `_repos_PROVIDER.py` helper with its own
dependency metadata. `repos` discovers executable helpers in `~/.local/bin/`;
provider names must start with a lowercase letter and contain only lowercase
letters, digits, underscores, or hyphens. Home Manager keeps underscore-prefixed
helpers importable with their file extensions. The commit hook discovers every
`_repos_*.py` helper and checks the shared commands, help behavior, rejection of
unknown commands, and provider tests. Run
`./dotfiles/ndtk/tests/test_git_repos.py` from the repository root to run the
same checks manually.

The rewritten commands include local tests:

- `find-uncommitted unit-test`
- `save_cloned_repos unit-test`
- `repos azure test`
- `repos github test`
- `repos forgejo test`
- `repos local test`

The updater reads `NDTK_BITBUCKET_HOST` for the throttled Bitbucket host,
defaulting to `bitbucket.org`. `NDTK_AZURE_USERNAME` supplies a fallback
username for PAT authentication, defaulting to `git`. Work-specific values
belong in the work profile. To use `repos azure`, copy
`~/.config/ndtk/azure.env.example` to `azure.env` and supply your Azure
settings. Keep credentials out of Git.
