# Lean 4 setup

1. Check for `lean-toolchain`, `flake.nix`, and a Lake configuration in the
   target project. Use its existing trusted dev shell and pinned toolchain.
   `command -v lean` checks the current PATH without running a toolchain shim.
   With Elan, inspect installed toolchains with `elan toolchain list`; even
   `lean --version` can fetch a missing toolchain.
2. If the project has no usable Lean, ask before fetching or installing
   anything. For a standalone proof, use a temporary Nix shell with `lean4` from
   a pinned nixpkgs revision. Do not pipe installers to a shell, change Elan’s
   global default, or modify project pins to run the proof.
3. Use Lean's standard library first. Start with `import Std.Tactic.BVDecide`
   for bit-vector proofs and run `lean <file>.lean` with the selected toolchain.
   Keep experiments in a scratch directory unless the user wants them saved.

Use `lake env lean` only in a trusted, prepared Lake project when its imports
are needed: a Lake configuration can run project code. Use Plausible or Mathlib
if already installed and useful. If a dependency is missing, explain what would
change and obtain approval before modifying the project's existing Lake
configuration or fetching code.
