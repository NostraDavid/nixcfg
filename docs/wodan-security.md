# Wodan security controls

## Codex

New Codex sessions use the routine workspace policy and automatic review of
approval requests. The shell has no general network access. The policy hides
selected credential directories and project .env files, and filters common
secret variable names. Other readable files, model inputs, plugins and MCP
servers remain separate trust boundaries. An application such as T3 can override
the policy. Check the effective sandbox in the session before working with
untrusted input. Avoid full access for routine work.

Enable a specific integration for one CLI session. For example, run
`codex -c mcp_servers.dbhub.enabled=true` or
`codex -c mcp_servers.playwright.enabled=true`. Inspect the defaults with
`codex mcp list`. This does not change other clients. T3 Connect is a separate
account setting. Check it with `~/.t3/bin/t3 status`.

## Imported skills

Run `just security-skills` to see changes proposed by the flake. The seven
external skill inputs use the separate revisions and NAR hashes in
[skill-sources.json](../pkgs/skill-sources.json). The initial pins preserve the
previously committed versions. They do not certify the contents. Review the
upstream diff, scripts, hooks, links and network destinations outside the
agent's discovery paths before promoting a single locked entry in a reviewed
commit. Keep the old entry to defer or roll back an update. Other fixed-source
recipes keep their own pins. Locally edited skills and client-managed plugin
caches are monitored for changes, without an installation gate.

## Local checks

Home Manager installs three user timers on Wodan. Inventory runs hourly, Nix
content verification daily and ClamAV weekly. The latter updates its own
signatures and scans active Nix outputs and selected user software. It never
removes files. Inspect warnings about skipped data even after a successful scan.
Only failed integrity and malware checks trigger desktop notifications.
Inventory failures stay silent. Check the user journal and
`~/.local/state/wodan-audit`. Logs and reports are private and overwritten by
the next run. Changes to files owned by your user can also change the baseline.
Keep independent backups for incident response.

Run `wodan-audit inventory` to refresh the manifest. Review `current` on first
use or `changes.diff` later. Use `sha256sum current` in the state directory and
`just security-accept DIGEST` from the repository after review. The digest binds
acceptance to the reviewed snapshot. No automatic re-approval occurs. Run
`bash checks/test-wodan-audit.sh` to test with a temporary home.

On Wodan, `just update` runs `just security-candidate` on the system and user
package build graph. Review `high.tsv` and `matches.json`. This includes build
dependencies and may miss services outside those package sets. A version match
can be a false positive, especially for backports. Use `just security-report`
for the [broader VEX comparison](security-vex.md).

To pause the checks, stop the three timers with
`systemctl --user stop 'wodan-audit-*.timer'`. Revert the corresponding Git
changes and activate the previous Home Manager configuration for a lasting
rollback. This does not turn T3 Connect back on.
