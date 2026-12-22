# Code navigation

For cross-file questions, callers and change impact, start with the
`codebase-memory` MCP server. Match the absolute Git checkout root to
`root_path` in `list_projects`, then use that project's name with
`index_status`, `search_graph` and `trace_path`. Stay within the current
repository and its worktree. The server indexes and watches the checkout
automatically.

Use `get_code_snippet` for focused reads and `detect_changes` to check the
impact of a diff. Verify important results against the source. For Nix
composition use the evaluated module graph where available. Reserve CTX for
session history.

## When a graph query fails

- Treat `name_pattern` as a regular expression. Escape literal metacharacters.
  If the server rejects the pattern, retry once with a simple symbol name.
- For `trace_path`, select a function or method from `search_graph` in the
  intended file. Use its qualified name. Read documentation hits directly.
- If the checkout is missing, still indexing or stale, continue with the local
  tools below. Recheck readiness before relying on graph results. An empty
  result alone cannot rule out callers.
- If indexing hits a resource limit, skip further indexing attempts for that
  task. Report the affected checkout and the limit. Leave the shared memory
  budget unchanged unless the user requests a change.

## Local tools

Use `rg` for exact text and candidate references, `fd` for paths, `probe` for
ranked discovery and enclosing syntax, and `ctags` for symbol definitions. Use
`ast-grep` for structural patterns and rewrite previews. Use `cloc` for language
counts, `lizard` for function complexity, and Git for change history.

Use `fzf` to select paths or search results and `sd` to replace text. Use
`semble` for semantic code search on x86_64 Linux.

`features/code-navigation/` in nixcfg contains tools that you invoke directly
from the terminal. Editor extensions and language servers belong to the editor
and development tooling. One shared base supplies these terminal tools on all
six physical hosts. Semble is available only on x86_64 Linux.

These tools run on demand. Scope each invocation to the relevant source paths
and exclude generated dependencies such as `.direnv` and `node_modules`. Text
and syntax matches do not establish symbol identity. Use the project's language
server or compiler when exact references or types are required.

For cross-file investigation, structural edits, or the commands for these tools,
follow `~/.agents/skills/nav/SKILL.md` when installed.
