# Rebuild the offline module diagrams and the reviewable usage snapshot.
[group('maintenance')]
module-map:
  @nix shell --inputs-from . nixpkgs#python3 nixpkgs#graphviz --command python3 scripts/module_map.py generate

# Fail if the committed module map no longer matches evaluated imports.
[group('maintenance')]
module-map-check:
  @python3 checks/test-module-map.py
  @python3 scripts/module_map.py check

# Run architecture fixtures and check the map while writing the CI HTML artifact.
[group('maintenance')]
module-map-ci:
  @python3 checks/test-architecture.py
  @python3 scripts/module_map.py check --render

# Show filesystem and Nix store usage quickly.
[group('maintenance')]
space:
  @df -h /
  @sudo du -sh /nix/store

# Show current GC roots (trimmed).
[group('maintenance')]
roots:
  @sudo nix-store --gc --print-roots | sed -n '1,120p'

# Show the largest retained system generations.
[group('maintenance')]
system-gen-sizes:
  @for p in /nix/var/nix/profiles/system-*-link; do readlink -f "$p"; done | sort -u | xargs -r nix path-info -Sh | sort -h | tail -n 20

# Delete all non-current generations (system + user), then garbage collect.
[group('maintenance')]
gc:
  @sudo nix-collect-garbage -d
  @nix-collect-garbage -d
  @rm -f ./result

# Keep only recent generations by age, then garbage collect.
[group('maintenance')]
[arg('noninteractive', long='non-interactive', value='-n')]
gc-old days="14" noninteractive="":
  @sudo {{noninteractive}} nix-env --profile /nix/var/nix/profiles/system --delete-generations "$(printf '%s' '{{days}}' | sed 's/d$//')d"
  @home-manager expire-generations "-$(printf '%s' '{{days}}' | sed 's/d$//') days"
  @nix-collect-garbage -d
  @rm -f ./result

# Deduplicate identical files in /nix/store.
[group('maintenance')]
optimise-store:
  @sudo nix store optimise

# Expire old Home Manager generations.
[group('maintenance')]
cleanup-home-manager older_than="30 days":
  @{{nix_clean_env}} home-manager expire-generations "{{older_than}}"

# Delete old Nix generations and run garbage collection.
[group('maintenance')]
cleanup-nix older_than="14d":
  @{{nix_clean_env}} nix-collect-garbage --delete-older-than {{older_than}}

# Garbage collect and optimise the Nix store.
[group('maintenance')]
cleanup-store:
  @{{nix_clean_env}} nix store gc
  @{{nix_clean_env}} nix store optimise

# Clean Home Manager generations, old Nix generations, and the store.
[group('maintenance')]
cleanup older_than_hm="30 days" older_than_nix="14d":
  @just cleanup-home-manager "{{older_than_hm}}"
  @just cleanup-nix {{older_than_nix}}
  @just cleanup-store
# Enforce declared architecture and effective host capabilities.
[group('maintenance')]
architecture-check:
  @python3 checks/test-architecture.py
  @nix eval --impure --json --expr 'import ./checks/architecture.nix {}'

# Check declared Den architecture without evaluating native configurations.
[group('maintenance')]
architecture-structure-check:
  @nix eval --impure --json --file scripts/module-graph.nix \
    --apply 'f: let inherit ((f {}).policy) valid report; in if valid then true else throw (builtins.toJSON report)'
