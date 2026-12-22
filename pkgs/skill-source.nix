# Flake updates propose revisions. Only this separately reviewed set is deployed.
name: builtins.fetchTree (builtins.fromJSON (builtins.readFile ./skill-sources.json)).${name}
