# Personal project rules

Treat declarative configuration as authoritative for desired state. Verify
actual state separately when authorized. Report drift and propose restoring the
declarations; do not silently adopt a manual change. Label historical
observations and unverified assumptions.

For new services, reuse the existing private platform before proposing another
provider or parallel service. Explain why any exception is necessary. A
repository can use its own build tools; shared infrastructure must remain usable
without knowing the workstation configuration.

Investigate dependencies across confirmed personal projects as needed. Limit
edits to the requested repositories. Ask before changing another checkout,
deploying, migrating data, changing access, or repairing live resources. Never
put credentials, private keys, live variable files or state in Git.

Prepare and test security patches automatically. Review routine updates in the
affected service only. Plan major upgrades and data migrations explicitly and
obtain approval. Keep workstation upgrades independent of guest pins.
