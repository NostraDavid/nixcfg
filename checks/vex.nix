let
  flake = builtins.getFlake (toString ../.);
  wodan = flake.nixosConfigurations.wodan;
  statementId = "https://example.invalid/vex/test-conditional";
  fixture = builtins.toFile "vex-condition-test.json" (builtins.toJSON {
    "@context" = "https://openvex.dev/ns/v0.2.0";
    "@id" = "https://example.invalid/vex/test";
    author = "nixcfg test fixture";
    timestamp = "2026-10-12T00:00:00Z";
    version = 1;
    statements = [
      {
        "@id" = statementId;
        vulnerability.name = "TEST-CONDITIONAL";
        products = [{"@id" = "pkg:nix/test-fixture@1";}];
        status = "not_affected";
        justification = "vulnerable_code_not_present";
        status_notes = "[nixos-vex:condition=no-user-mounts]";
      }
    ];
  });
  evaluate = enable:
    (wodan.extendModules {
      modules = [
        ({lib, ...}: {
          nixosVex.feed = fixture;
          services.udisks2.enable = lib.mkForce enable;
        })
      ];
    }).config.nixosVex;
  holds = evaluate false;
  fails = evaluate true;
  busyboxCVEs = ["CVE-2024-58251" "CVE-2025-46394"];
  busyboxStatements = vex:
    builtins.filter (s: builtins.elem s.vulnerability.name busyboxCVEs) vex.generated.statements;
  withBusybox = wodan.config.nixosVex;
  withoutBusybox =
    (wodan.extendModules {
      modules = [
        ({lib, ...}: {home-manager.users.david.home.packages = lib.mkForce [];})
      ];
    }).config.nixosVex;
  keptWithoutBusybox = busyboxStatements withoutBusybox;
in
  assert builtins.length holds.generated.statements == 1;
  assert holds.dropped == {};
  assert fails.generated.statements == [];
  assert fails.dropped."no-user-mounts" == [statementId];
  assert !withBusybox.conditions.no-full-busybox;
  assert busyboxStatements withBusybox == [];
  assert withBusybox.dropped.no-full-busybox == map (s: s."@id") keptWithoutBusybox;
  assert withoutBusybox.conditions.no-full-busybox;
  assert map (s: s.vulnerability.name) keptWithoutBusybox == busyboxCVEs; true
