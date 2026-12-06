#!/usr/bin/env python3
"""Check the Git policy and the removal path without contacting FreeIPA."""

import importlib.util
import tempfile
from pathlib import Path
from types import SimpleNamespace
from typing import Any
from unittest.mock import patch

script = Path(__file__).resolve().parents[1] / "scripts/freeipa-policy.py"
spec = importlib.util.spec_from_file_location("freeipa_policy", script)
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)

known, groups, hostgroups, hbac, sudo_rules, enforce_hbac = policy.policy_groups()
assert groups["grp-nextcloud-user"]["members"] == {"nostradavid"}
assert known == {
    "admin",
    "engi",
    "ldap_tester",
    "mediacenter",
    "nostradavid",
    "nostradavid-adm",
    "poweremperor",
    "poweremperor-adm",
}
assert groups["grp-forgejo-user"]["members"] == {
    "nostradavid",
    "poweremperor",
    "engi",
    "ldap_tester",
    "nostradavid-adm",
    "poweremperor-adm",
}
assert groups["grp-forgejo-admin"]["members"] == {
    "nostradavid-adm",
    "poweremperor-adm",
}
assert groups["admins"]["members"] == {"admin", "nostradavid-adm", "poweremperor-adm"}
assert groups["media-center"]["members"] == {"mediacenter"}
assert groups["grp-guest-admin"]["members"] == {"engi"}
assert groups["grp-guest-admin"]["posix"]
for name in (
    "admins",
    "grp-infra-admin",
    "grp-proxmox-admin",
    "grp-ro-monitor",
    "grp-vm-operator",
    "grp-forgejo-admin",
):
    assert "engi" not in groups[name]["members"], name
assert set(hostgroups) == {"hg-identity", "hg-network", "hg-storage", "hg-guest-admin"}
assert hostgroups["hg-guest-admin"] == {
    "ldap.example.invalid",
    "pihole.example.invalid",
    "datavault.example.invalid",
}
assert hbac["hbac-guest-admin"] == {
    "groups": ["grp-guest-admin"],
    "hostgroups": ["hg-guest-admin"],
    "services": ["sshd", "login", "sudo", "sudo-i"],
}
assert sudo_rules["sudo-guest-admin"] == {
    "groups": ["grp-guest-admin"],
    "hostgroups": ["hg-guest-admin"],
}
assert len(hbac) == len(sudo_rules) == 3
assert not enforce_hbac


def existing_group(name: str, _env: dict[str, str]) -> dict[str, Any]:
    members = (
        {"nostradavid", "poweremperor", "mediacenter"}
        if name == "grp-forgejo-user"
        else set()
    )
    return {"members": members, "posix": groups[name]["posix"]}


with patch.object(policy, "current_group", side_effect=existing_group):
    changes = policy.differences(groups, {})
assert changes["grp-forgejo-user"][1] == {
    "engi",
    "ldap_tester",
    "nostradavid-adm",
    "poweremperor-adm",
}
assert changes["grp-forgejo-user"][2] == {"mediacenter"}

hbac_entry = SimpleNamespace(
    returncode=0,
    stdout=(
        "dn: ipaUniqueID=test,cn=hbac,dc=example-net,dc=empire\n"
        "memberUser: cn=grp-infra-admin,cn=groups,cn=accounts,dc=example-net,dc=empire\n"
        "memberHost: cn=hg-identity,cn=hostgroups,cn=accounts,dc=example-net,dc=empire\n"
        "memberService: cn=sshd,cn=hbacservices,cn=hbac,dc=example-net,dc=empire\n"
        "ipaEnabledFlag: TRUE\n"
    ),
)
with patch.object(policy, "command", return_value=hbac_entry):
    hbac_state = policy.current_rule("hbac", "hbac-platform-admin", {})
assert hbac_state == {
    "users": set(),
    "groups": {"grp-infra-admin"},
    "hostgroups": {"hg-identity"},
    "services": {"sshd"},
    "enabled": True,
}


def fake_hbactest(args: list[str], **_kwargs: object) -> SimpleNamespace:
    denied = ("--user=engi" in args and "--rules=hbac-platform-admin" in args) or (
        "--user=ldap_tester" in args and "--rules=hbac-guest-admin" in args
    )
    return SimpleNamespace(
        returncode=1 if denied else 0,
        stdout=f"Access granted: {not denied}\n",
        stderr="",
    )


with patch.object(policy.subprocess, "run", side_effect=fake_hbactest):
    policy.test_hbac({})
print("FreeIPA policy expansion and exact membership diff passed.")

with (
    patch.object(
        policy, "ldap_entry", return_value={"description": ["Managed by OpenBao"]}
    ),
    patch.object(policy, "command") as command,
):
    policy.bootstrap_proxmox_reader({})
    command.assert_not_called()

with tempfile.TemporaryDirectory() as directory:
    password_path = Path(directory) / "rotator-password"
    with (
        patch.object(policy, "OPENBAO_ROTATOR_PASSWORD", password_path),
        patch.object(policy, "ldap_entry", return_value=None),
        patch.object(
            policy.subprocess, "run", return_value=SimpleNamespace(returncode=0)
        ) as modify,
    ):
        policy.bootstrap_openbao({})
        ldif = modify.call_args.kwargs["input"]
        assert password_path.stat().st_mode & 0o777 == 0o600
        assert '(targetattr="userPassword")' in ldif
        assert (
            '(targetfilter="(|(uid=openbao-rotator)(uid=forgejo-reader)(uid=proxmox-reader)(uid=nextcloud-reader))")'
            in ldif
        )
        assert 'allow (write) userdn="ldap:///uid=openbao-rotator,' in ldif
        assert '(targetattr="uid || objectClass")' in ldif
        assert "Directory Manager" not in ldif
        assert "uid=nextcloud-reader,cn=sysaccounts" in ldif

print("OpenBao directory delegation and legacy password-reset guard passed.")
