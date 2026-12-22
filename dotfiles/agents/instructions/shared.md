# Shared agent instructions

## Common rules

Read and follow every instruction file in this section.

### Tool calls and shell commands

`~/.agents/instructions/batch-instructions.md` to batch independent tool calls
while keeping dependent operations sequential.

`~/.agents/instructions/cli-proxy-policy.md` to choose CLI output wrappers while
preserving errors and essential output.

`~/.agents/instructions/shell-command-history.md` to run shell commands with
`login: false` and keep them out of shell history.

### CLI availability

When choosing a CLI for code, data, Nix packages, logs, or verification, consult
[cli-tools.md](cli-tools.md) for available tools and profile coverage.

### Python

Use `uv run` instead of invoking system `python` or `python3` directly, even for
one-liners and heredocs. For standalone snippets, use
`uv run --no-project --isolated --managed-python python` with `-c` or `-`. For
project scripts and tests, use `uv run` in the project or its documented task
runner. If `uv` is unavailable, ask before falling back to system Python.

### Tabular data in shell commands

For one-off CSV or TSV filtering, field selection, aggregation, and format
conversion, use Miller (`mlr`) when available. Select the input and output
formats explicitly. Quote expressions with single quotes to preserve `$field`
references. Write output to a separate file to preserve the input.

```bash
mlr --csv filter '$score >= 10' then cut -f name,score input.csv
mlr --itsv --ojson cat input.tsv
```

Check `mlr --help` and `mlr VERB --help` for the installed version. If `mlr` is
unavailable, use the task's existing data tools. Keep Python analyses in the
existing Python workflow.

### Code navigation

`~/.agents/instructions/code-navigation.md` to use the `codebase-memory` MCP
server for cross-file analysis and choose CLI tools for focused searches.

`~/.agents/instructions/semble.md` to locate code by meaning when exact text
searches are too broad.

### Project memory

`~/.agents/instructions/memory.md` to retrieve prior project context and save
durable decisions to the configured memory backend.

### Application configuration

`~/.agents/instructions/application-configuration.md` to choose dotfiles for
application settings and Home Manager for links and integrations.

### Commits and working checkout

`~/.agents/instructions/commit-style.md` to write commit messages with the
required scope-first format.

`~/.agents/instructions/worktrees.md` to choose the working checkout and
preserve existing changes and branches.

### AI use

`~/.agents/instructions/eu-ai-act.md` to identify AI uses that need a risk
check, human oversight, or approval before sharing sensitive data.

## Repository classification and context isolation

Before loading environment-specific documents or project memory, check the
repository instructions and all fetch and push remotes, not just `origin`. Match
the actual host and owner, resolving known SSH aliases. The machine running the
agent does not determine repository ownership.

- Personal: the exact Forgejo host listed in the first field of
  `~/dev/Thaumatorium/proxmox-infra/trunk/infra/workstations/dotfiles/client_ids`
  (all owners, if configured) or `NostraDavid/*` on GitHub.
- Work: explicitly identified employer projects or employer organizations.
- Without remotes, inherit only an unambiguous parent project context.

If evidence conflicts or classification remains unclear, ask before loading
environment-specific context. Keep work and personal infrastructure separate in
both directions, including lookups, examples and generated configuration. For
work, use the employer's instructions only for that environment.

Only for personal application setup, deployment, hosting, networking, identity
or storage tasks, read `~/.agents/instructions/personal/infrastructure.md`.

## Conditional skills

Read and follow each skill when its condition applies.

### Git pushes

For personal repositories, including NostraDavid/nixcfg, commit the requested
changes in the current checkout and push the current branch to its configured
destinations. Verify the remote revision. Create a branch, worktree or PR, or
monitor and repair CI, only when the user asks for that separately.

For work repositories, follow `~/.agents/skills/push/SKILL.md` only when the
user explicitly invokes `$push` in Codex or `@push` in OpenCode. For a plain
push request, push the current branch according to the repository's Git rules.
Determine the scope from the repository's instructions and remote owner. A
personal checkout on a work machine still uses the personal workflow.

### MCP from the terminal

When a task needs MCP tools from a terminal or script, or the agent lacks a
native MCP connection, follow `~/.agents/skills/mcporter/SKILL.md`.

### Audio notifications

Before asking the user a question, reporting a blocked task, or handing over a
completed task, follow `~/.agents/audio-notify/SKILL.md` to play the required
audio notification.

### Library documentation

When external library documentation is needed, use
`~/.agents/skills/c7/SKILL.md` to retrieve documentation for the relevant API
and version.

### Task tracking

When tracking work in a repository configured for Beads, use
`~/.agents/skills/beads/SKILL.md` to track tasks, dependencies, ownership, and
completion in the repository's existing tracker.
