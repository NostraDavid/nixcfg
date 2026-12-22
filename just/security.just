[group('security')]
secrets-check:
  @nix shell .#legacyPackages.x86_64-linux.unstable.sops .#legacyPackages.x86_64-linux.age .#legacyPackages.x86_64-linux.openssh --command bash checks/test-wodan-secrets.sh

# Activate only after the Wodan Home Manager unit is installed.
[group('security')]
secrets-enroll-openbao recovery:
  #!/usr/bin/env bash
  set -euo pipefail
  [[ $(hostname -s) == wodan ]]
  systemctl --user is-enabled --quiet sops-nix.service
  bash scripts/enroll-openbao-maintenance.sh {{quote(recovery)}}
  systemctl --user restart sops-nix.service
  key="$HOME/.ssh/openbao-maintenance"
  [[ -L $key && $(realpath "$key") == "$XDG_RUNTIME_DIR/"* && $(stat -Lc '%a' "$key") == 400 ]]
  ssh-keygen -y -P '' -f "$key" | cut -d ' ' -f1-2 | cmp -s - <(cut -d ' ' -f1-2 "$key.pub")

[group('security')]
security-vex host=default_host out_dir="reports/security":
  @./scripts/security-report.sh vex "{{host}}" "{{out_dir}}"

[group('security')]
security-report host=default_host out_dir="reports/security":
  @./scripts/security-report.sh report "{{host}}" "{{out_dir}}"

[group('security')]
security-target host=default_host:
  @target="$(nix build --no-link --print-out-paths .#nixosConfigurations.\"{{host}}\".config.system.build.toplevel)"; \
  if [ -z "$target" ]; then echo "Failed to resolve NixOS system path" >&2; exit 1; fi; \
  printf '%s\n' "$target"

[group('security')]
security-vulnix host=default_host strict="false":
  @target="$(just security-target "{{host}}")"; \
  echo "Scanning $target with vulnix"; \
  rc=0; vulnix "$target" || rc=$?; \
  if [ "$rc" -eq 2 ] && [ "{{strict}}" != "true" ]; then echo "vulnix reported vulnerabilities; continuing because strict=false"; exit 0; fi; \
  exit "$rc"

[group('security')]
security-sbom host=default_host out_dir="reports/security":
  @report_dir="{{out_dir}}/{{host}}"; \
  target="$(just security-target "{{host}}")"; \
  mkdir -p "$report_dir"; \
  echo "Generating SBOM artifacts for $target in $report_dir"; \
  sbomnix "$target" --csv "$report_dir/sbom.csv" --cdx "$report_dir/sbom.cdx.json" --spdx "$report_dir/sbom.spdx.json"

[group('security')]
security-osv host=default_host out_dir="reports/security" format="table":
  @report_dir="{{out_dir}}/{{host}}"; \
  sbom="$report_dir/sbom.cdx.json"; \
  if [ ! -f "$sbom" ]; then echo "CycloneDX SBOM ontbreekt, genereer die eerst in $report_dir" >&2; exit 1; fi; \
  echo "Scanning $sbom with osv-scanner"; \
  osv-scanner scan source -L "$sbom" --format "{{format}}"

[group('security')]
security-grype host=default_host out_dir="reports/security" fail_on="":
  @report_dir="{{out_dir}}/{{host}}"; \
  sbom="$report_dir/sbom.cdx.json"; \
  if [ ! -f "$sbom" ]; then echo "CycloneDX SBOM ontbreekt, genereer die eerst in $report_dir" >&2; exit 1; fi; \
  if [ -n "{{fail_on}}" ]; then grype "sbom:$sbom" --fail-on "{{fail_on}}"; else grype "sbom:$sbom"; fi

[group('security')]
security-smoke host=default_host:
  @just security-sbom "{{host}}" reports/security-smoke
  @just security-osv "{{host}}" reports/security-smoke
  @just security-grype "{{host}}" reports/security-smoke critical

[group('security')]
certificate-trust-check:
  nix build .#checks.x86_64-linux.certificate-trust --no-link

[group('security')]
[positional-arguments]
python-ca-audit *paths:
  python3 scripts/repair-python-ca.py "$@"

[group('security')]
[positional-arguments]
python-ca-repair *paths:
  python3 scripts/repair-python-ca.py --apply "$@"

[group('security')]
[positional-arguments]
security-check *args:
  @python3 scripts/security-intel.py "$@"

[group('security')]
security-intel-check:
  @python3 checks/test-security-intel.py
  @python3 checks/test-security-report.py

# Compare proposed flake inputs with the independently pinned skill sources.
[group('security')]
security-skills:
  @jq -r --slurpfile pins pkgs/skill-sources.json '.nodes as $nodes | $pins[0] | to_entries[] | select(.value != $nodes[.key].locked) | "Pending skill review: \(.key) \(.value.rev) -> \($nodes[.key].locked.rev)"' flake.lock

[group('security')]
security-accept digest:
  @wodan-audit accept {{quote(digest)}}

# Analyse the candidate build graph without building or switching the system.
[group('security')]
security-candidate:
  #!/usr/bin/env bash
  set -euo pipefail
  drv="$(nix eval --impure --raw --expr '
    let host = (builtins.getFlake (toString ./.)).nixosConfigurations.wodan;
    in (host.pkgs.linkFarm "wodan-candidate" {
      system = host.config.system.path;
      user = host.config.home-manager.users.david.home.path;
    }).drvPath')"
  bash scripts/wodan-audit.sh packages "$drv"
