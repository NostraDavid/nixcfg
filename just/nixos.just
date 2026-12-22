# Resolve local roots before sudo. Missing optional checkouts use public defaults.
site_options := 'source scripts/workstation-options.sh'

# Inspect the selected NixOS configuration from the flake.
[group('nixos')]
nixos-show host=default_host:
  @nix flake show .#nixosConfigurations."{{host}}"

# Update, switch, push to Cachix and collect garbage. Save the output for just fix.
[group('nixos')]
[script("python3", "scripts/update-review.py", "upgrade")]
upgrade:
    sudo -v
    # read times out every 30s and gets EOF when the upgrade shell closes its pipe.
    coproc {
        while read -r -t 30 || (( $? > 128 )); do
            sudo -n -v || break
        done
    }
    time (
        set -x
        just update
        just pkgs
        just switch --non-interactive
        just cachix-push-all
        just gc-old --non-interactive
    )

# Review the last upgrade in this checkout and apply verified repairs.
[group('nixos')]
fix:
  @python3 scripts/update-review.py fix

# Test a host configuration temporarily; reverts after reboot.
[group('nixos')]
test host=default_host:
  @{{site_options}}; \
  if [ "{{host}}" = "frigg" ]; then opts+=(--option max-jobs 2 --option cores 4); fi; \
  sudo nixos-rebuild test "${opts[@]}" --flake .#"{{host}}"

# Apply a host configuration immediately and persist across reboots.
[group('nixos')]
[arg('noninteractive', long='non-interactive', value='-n')]
switch host=default_host noninteractive="":
  @sudo {{noninteractive}} -v; \
  time { \
  {{site_options}}; \
  if [ "{{host}}" = "frigg" ]; then opts+=(--option max-jobs 2 --option cores 4); fi; \
  sudo {{noninteractive}} nixos-rebuild switch "${opts[@]}" --flake .#"{{host}}" 2>&1 | tee /tmp/just-switch.log; \
  if [ "{{host}}" = "wodan" ] && [ "$(hostname | cut -d . -f 1)" = "wodan" ]; then python3 scripts/snapshot-herdr-core.py; fi; \
  }

# Stage a host configuration for the next boot only.
[group('nixos')]
boot host=default_host:
  @{{site_options}}; \
  if [ "{{host}}" = "frigg" ]; then opts+=(--option max-jobs 2 --option cores 4); fi; \
  sudo nixos-rebuild boot "${opts[@]}" --flake .#"{{host}}"

# Build a VM for the selected host configuration.
[group('nixos')]
build-vm host=default_host:
  @{{site_options}}; nixos-rebuild build-vm "${opts[@]}" --flake .#"{{host}}"

# Safer deploy when disk pressure is high.
[group('nixos')]
switch-clean host=default_host days="14":
  @just gc-old "{{days}}"
  @just optimise-store
  @{{site_options}}; sudo nixos-rebuild test "${opts[@]}" --flake .#"{{host}}"
  @{{site_options}}; sudo nixos-rebuild switch "${opts[@]}" --flake .#"{{host}}"
