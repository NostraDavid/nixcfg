# Build a local flake package and push its output to Cachix.
[group('cachix')]
cachix-push package cache=default_cachix_cache:
  @path="$(nix build --print-out-paths .#"{{package}}")"; \
  cachix push "{{cache}}" "$path"

# Build and push the host's bulk package selection. Use cachix-push for a single excluded output.
[group('cachix')]
cachix-push-all cache=default_cachix_cache:
  @targets="$(NIXCFG_BULK_HOST="{{default_host}}" ./scripts/local-package-maint.sh cache-targets)"; \
  [[ -n "$targets" ]] || exit 0; \
  mapfile -t refs <<< "$targets"; \
  paths="$(nix build --no-link --print-out-paths "${refs[@]}")"; \
  printf '%s\n' "$paths" | cachix push "{{cache}}"

# Build, push, and pin a local flake package in Cachix forever.
[group('cachix')]
cachix-pin package cache=default_cachix_cache:
  @path="$(nix build --print-out-paths .#"{{package}}")"; \
  cachix push "{{cache}}" "$path"; \
  cachix pin "{{cache}}" "{{package}}" "$path" --keep-forever

# Build, push, and pin the current Codex package in Cachix forever.
[group('cachix')]
cachix-pin-codex cache=default_cachix_cache:
  @just cachix-pin codex "{{cache}}"

# List Cachix pins for a cache.
[group('cachix')]
cachix-pins cache=default_cachix_cache:
  @bash scripts/cachix-api.sh pins {{quote(cache)}}

# Remove a Cachix pin by name.
[group('cachix')]
cachix-unpin pin cache=default_cachix_cache:
  @bash scripts/cachix-api.sh unpin {{quote(cache)}} {{quote(pin)}}

# Clear all store paths and pins while retaining the cache and its signing key.
[group('cachix')]
cachix-clear cache=default_cachix_cache:
  @bash scripts/cachix-api.sh clear {{quote(cache)}}
