#!/usr/bin/env python3
"""Reconcile Git-owned FreeIPA groups using a temporary admin Kerberos ticket."""

import os
import re
import secrets
import stat
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path
from typing import NotRequired, TypedDict


class Group(TypedDict):
    members: set[str]
    posix: bool
    existing: bool
    description: str


class CurrentGroup(TypedDict):
    members: set[str]
    posix: bool


class RuleState(TypedDict):
    users: set[str]
    groups: set[str]
    hostgroups: set[str]
    enabled: bool
    services: NotRequired[set[str]]


Groups = dict[str, Group]
Rules = dict[str, dict[str, list[str]]]
GroupChanges = dict[str, tuple[bool, set[str], set[str]]]
AccessChanges = dict[
    tuple[str, str], tuple[bool, dict[str, set[str]], dict[str, set[str]], bool]
]

ROOT = Path(__file__).resolve().parents[1]
POLICY = ROOT / "infra/freeipa/policy.toml"
CA = ROOT / "certs/freeipa.crt"
DOMAIN = "dc=example-net,dc=empire"
GROUP_BASE = f"cn=groups,cn=accounts,{DOMAIN}"
USER_BASE = f"cn=users,cn=accounts,{DOMAIN}"
HOST_BASE = f"cn=computers,cn=accounts,{DOMAIN}"
HOSTGROUP_BASE = f"cn=hostgroups,cn=accounts,{DOMAIN}"
HBAC_BASE = f"cn=hbac,{DOMAIN}"
SUDO_BASE = f"cn=sudorules,cn=sudo,{DOMAIN}"
SERVER = "ldap.example.invalid"
NAME = re.compile(r"[a-z][a-z0-9_-]*\Z")
PROXMOX_READER_DN = f"uid=proxmox-reader,cn=sysaccounts,cn=etc,{DOMAIN}"
PROXMOX_READER_PASSWORD = Path.home() / ".local/state/nixcfg/proxmox-ldap-bind-password"
OPENBAO_ROTATOR_PASSWORD = Path.home() / ".local/state/nixcfg/openbao-rotator-password"


def require(condition: object, message: str) -> None:
    if not condition:
        raise ValueError(message)


def policy_groups() -> tuple[set[str], Groups, dict[str, set[str]], Rules, Rules, bool]:
    policy = tomllib.loads(POLICY.read_text())
    known = set(policy["people"]["known"])
    teams = policy["teams"]
    roles = policy["roles"]
    grants = policy["grants"]
    require(
        known and all(NAME.fullmatch(name) for name in known), "Invalid account name"
    )
    require(set(teams).isdisjoint(roles), "A team and a role share a name")
    for members in [*teams.values(), *roles.values()]:
        require(set(members) <= known, "Team or role refers to an unknown account")
    require(
        set(roles["platform-admin"]).isdisjoint(
            set().union(*(set(members) for members in teams.values()))
        ),
        "Admin identities must not be team members",
    )

    groups = {
        name: {
            "members": set(members),
            "posix": False,
            "existing": False,
            "description": f"Team {name.removeprefix('team-')}",
        }
        for name, members in teams.items()
    }
    for name, grant in grants.items():
        members = set(grant.get("users", []))
        for team in grant.get("teams", []):
            members.update(teams[team])
        for role in grant.get("roles", []):
            members.update(roles[role])
        require(members <= known, f"{name} refers to an unknown account")
        groups[name] = {
            "members": members,
            "posix": grant.get("posix", False),
            "existing": grant.get("existing", False),
            "description": grant.get("description", name),
        }
    require(
        len(groups) == len(teams) + len(grants), "A team and a grant share a group name"
    )
    require(all(NAME.fullmatch(name) for name in groups), "Invalid group name")
    require(groups["admins"]["existing"], "The built-in admins group must exist")
    require(
        groups["admins"]["members"] == {"admin", *roles["platform-admin"]},
        "The admins group must include admin and every platform admin",
    )
    require(
        groups["grp-forgejo-admin"]["members"] <= groups["grp-forgejo-user"]["members"],
        "Forgejo admins must also be able to sign in",
    )
    hostgroups = {name: set(hosts) for name, hosts in policy["hostgroups"].items()}
    require(all(NAME.fullmatch(name) for name in hostgroups), "Invalid hostgroup name")
    hbac = policy["hbac"]
    sudo_rules = policy["sudo"]
    for name, rule in [*hbac.items(), *sudo_rules.items()]:
        require(NAME.fullmatch(name), "Invalid access rule name")
        require(
            set(rule.get("users", [])) <= known, f"{name} refers to an unknown account"
        )
        require(
            set(rule.get("groups", [])) <= groups.keys(),
            f"{name} refers to an unknown group",
        )
        require(
            set(rule["hostgroups"]) <= hostgroups.keys(),
            f"{name} refers to an unknown hostgroup",
        )
    return (
        known,
        groups,
        hostgroups,
        hbac,
        sudo_rules,
        policy["settings"]["enforce_hbac"],
    )


def command(
    args: list[str], env: dict[str, str], *, allow_missing: bool = False
) -> subprocess.CompletedProcess[str]:
    # Callers select the executable and pass arguments without a shell.
    result = subprocess.run(args, env=env, text=True, capture_output=True, check=False)  # noqa: S603
    if result.returncode and not (allow_missing and result.returncode == 32):
        details = result.stderr.strip().splitlines()
        raise RuntimeError(
            f"{' '.join(args[:2])}: {details[-1] if details else result.returncode}"
        )
    return result


def ldap_entry(
    dn: str,
    attributes: list[str],
    env: dict[str, str],
    *,
    scope: str = "base",
    filter_string: str = "(objectClass=*)",
) -> dict[str, list[str]] | None:
    result = command(
        [
            "ldapsearch",
            "-Q",
            "-Y",
            "GSSAPI",
            "-N",
            "-LLL",
            "-o",
            "ldif-wrap=no",
            "-H",
            f"ldaps://{SERVER}",
            "-s",
            scope,
            "-b",
            dn,
            filter_string,
            *attributes,
        ],
        env,
        allow_missing=True,
    )
    if result.returncode == 32:
        return None
    values = {}
    for line in result.stdout.splitlines():
        if ": " in line:
            key, value = line.split(": ", 1)
            if key.lower() == "dn" and "dn" in values:
                raise RuntimeError(
                    f"LDAP returned multiple entries for {filter_string}"
                )
            values.setdefault(key.lower(), []).append(value)
    return values if "dn" in values else None


def current_group(name: str, env: dict[str, str]) -> CurrentGroup | None:
    entry = ldap_entry(f"cn={name},{GROUP_BASE}", ["member", "gidNumber"], env)
    if entry is None:
        return None
    members = set()
    for dn in entry.get("member", []):
        suffix = f",{USER_BASE}"
        if not dn.lower().endswith(suffix):
            raise RuntimeError(f"{name} has a nested or external member: {dn}")
        member = dn[: -len(suffix)]
        if not member.startswith("uid="):
            raise RuntimeError(f"Unexpected member in {name}: {dn}")
        members.add(member.removeprefix("uid="))
    return {"members": members, "posix": "gidnumber" in entry}


def names_in_dns(dns: list[str], rdn: str, base: str) -> set[str]:
    names = set()
    suffix = f",{base}".lower()
    for dn in dns:
        if not dn.lower().endswith(suffix) or not dn.lower().startswith(f"{rdn}="):
            raise RuntimeError(f"Unexpected policy member DN: {dn}")
        names.add(dn[: -len(suffix)].split("=", 1)[1])
    return names


def current_hostgroup(name: str, env: dict[str, str]) -> set[str] | None:
    entry = ldap_entry(f"cn={name},{HOSTGROUP_BASE}", ["member"], env)
    return (
        None
        if entry is None
        else names_in_dns(entry.get("member", []), "fqdn", HOST_BASE)
    )


def current_rule(kind: str, name: str, env: dict[str, str]) -> RuleState | None:
    base = HBAC_BASE if kind == "hbac" else SUDO_BASE
    attributes = ["memberUser", "memberHost", "ipaEnabledFlag"]
    if kind == "hbac":
        attributes += [
            "memberService",
            "userCategory",
            "hostCategory",
            "serviceCategory",
        ]
    else:
        attributes += [
            "cmdCategory",
            "userCategory",
            "hostCategory",
            "ipaSudoRunAsUserCategory",
            "ipaSudoRunAsGroupCategory",
            "memberAllowCmd",
            "memberDenyCmd",
        ]
    entry = ldap_entry(base, attributes, env, scope="one", filter_string=f"(cn={name})")
    if entry is None:
        return None
    user_dns = entry.get("memberuser", [])
    group_dns = [dn for dn in user_dns if dn.lower().endswith(f",{GROUP_BASE}".lower())]
    person_dns = [dn for dn in user_dns if dn.lower().endswith(f",{USER_BASE}".lower())]
    require(
        len(group_dns) + len(person_dns) == len(user_dns),
        f"Unknown user member in {name}",
    )
    state: RuleState = {
        "users": names_in_dns(person_dns, "uid", USER_BASE),
        "groups": names_in_dns(group_dns, "cn", GROUP_BASE),
        "hostgroups": names_in_dns(entry.get("memberhost", []), "cn", HOSTGROUP_BASE),
        "enabled": entry.get("ipaenabledflag", []) == ["TRUE"],
    }
    if kind == "hbac":
        state["services"] = names_in_dns(
            entry.get("memberservice", []), "cn", f"cn=hbacservices,{HBAC_BASE}"
        )
        require(
            not any(
                entry.get(f"{category}category")
                for category in ("user", "host", "service")
            ),
            f"{name} has an unrestricted HBAC category",
        )
    else:
        require(
            entry.get("cmdcategory") == ["all"]
            and entry.get("ipasudorunasusercategory") == ["all"]
            and entry.get("ipasudorunasgroupcategory") == ["all"]
            and not any(
                entry.get(f"{category}category") for category in ("user", "host")
            )
            and not entry.get("memberallowcmd")
            and not entry.get("memberdenycmd"),
            f"{name} has unexpected sudo categories or commands",
        )
    return state


def differences(groups: Groups, env: dict[str, str]) -> GroupChanges:
    changes = {}
    for name, desired in sorted(groups.items()):
        current = current_group(name, env)
        if current is None and desired["existing"]:
            raise RuntimeError(f"Required existing group is missing: {name}")
        if (
            current is not None
            and name != "admins"
            and current["posix"] != desired["posix"]
        ):
            raise RuntimeError(f"Unexpected POSIX type for {name}")
        before = current["members"] if current else set()
        changes[name] = (
            current is None,
            desired["members"] - before,
            before - desired["members"],
        )
    return changes


def access_differences(
    hostgroups: dict[str, set[str]], hbac: Rules, sudo_rules: Rules, env: dict[str, str]
) -> AccessChanges:
    changes = {}
    for name, hosts in sorted(hostgroups.items()):
        current = current_hostgroup(name, env)
        changes[("hostgroup", name)] = (
            current is None,
            {"hosts": hosts - (current or set())},
            {"hosts": (current or set()) - hosts},
            False,
        )
    for kind, rules in (("hbac", hbac), ("sudo", sudo_rules)):
        for name, desired in sorted(rules.items()):
            current = current_rule(kind, name, env)
            fields = (
                ("users", "groups", "hostgroups", "services")
                if kind == "hbac"
                else ("users", "groups", "hostgroups")
            )
            added = {
                field: set(desired.get(field, []))
                - (current[field] if current else set())
                for field in fields
            }
            removed = {
                field: (current[field] if current else set())
                - set(desired.get(field, []))
                for field in fields
            }
            changes[(kind, name)] = (
                current is None,
                added,
                removed,
                current is not None and not current["enabled"],
            )
    return changes


def print_access_changes(changes: AccessChanges) -> bool:
    drift = False
    for (kind, name), (create, added, removed, disabled) in changes.items():
        if create:
            print(f"+ {kind} {name}")
            drift = True
        if disabled:
            print(f"+ enable {kind} {name}")
            drift = True
        for field, members in added.items():
            for member in sorted(members):
                print(f"+ {kind} {name} {field}: {member}")
                drift = True
        for field, members in removed.items():
            for member in sorted(members):
                print(f"- {kind} {name} {field}: {member}")
                drift = True
    return drift


def print_changes(changes: GroupChanges) -> bool:
    any_change = False
    for name, (create, added, removed) in changes.items():
        if create:
            print(f"+ group {name}")
            any_change = True
        for member in sorted(added):
            print(f"+ {name}: {member}")
            any_change = True
        for member in sorted(removed):
            print(f"- {name}: {member}")
            any_change = True
    return any_change


def ipa(args: list[str], env: dict[str, str]) -> None:
    command(["ipa", *args], env)


def apply_groups(groups: Groups, changes: GroupChanges, env: dict[str, str]) -> None:
    for name, (create, _, _) in changes.items():
        if create:
            ipa(
                [
                    "group-add",
                    name,
                    "--nonposix",
                    f"--desc={groups[name]['description']}",
                ],
                env,
            )
    # Add before removing so group updates never empty an app access group mid-run.
    for name, (_, added, _) in changes.items():
        for member in sorted(added):
            ipa(["group-add-member", name, f"--users={member}"], env)
    for name, (_, _, removed) in changes.items():
        for member in sorted(removed):
            ipa(["group-remove-member", name, f"--users={member}"], env)
    if print_changes(differences(groups, env)):
        raise RuntimeError("FreeIPA still differs from Git after apply")


# Keep creation, membership updates, and enabling in their security-sensitive order.
def apply_access(changes: AccessChanges, env: dict[str, str]) -> None:  # noqa: C901
    for (kind, name), (create, _, _, _) in changes.items():
        if not create:
            continue
        if kind == "hostgroup":
            ipa(["hostgroup-add", name, f"--desc=Host group {name}"], env)
        elif kind == "hbac":
            ipa(["hbacrule-add", name, f"--desc=Managed by nixcfg: {name}"], env)
        else:
            ipa(
                [
                    "sudorule-add",
                    name,
                    "--cmdcat=all",
                    "--runasusercat=all",
                    "--runasgroupcat=all",
                ],
                env,
            )
    commands = {
        ("hostgroup", "hosts"): ("hostgroup", "member", "hosts"),
        ("hbac", "users"): ("hbacrule", "user", "users"),
        ("hbac", "groups"): ("hbacrule", "user", "groups"),
        ("hbac", "hostgroups"): ("hbacrule", "host", "hostgroups"),
        ("hbac", "services"): ("hbacrule", "service", "hbacsvcs"),
        ("sudo", "users"): ("sudorule", "user", "users"),
        ("sudo", "groups"): ("sudorule", "user", "groups"),
        ("sudo", "hostgroups"): ("sudorule", "host", "hostgroups"),
    }
    for action, index in (("add", 1), ("remove", 2)):
        for (kind, name), change in changes.items():
            for field, members in change[index].items():
                prefix, target, option = commands[(kind, field)]
                for member in sorted(members):
                    ipa(
                        [f"{prefix}-{action}-{target}", name, f"--{option}={member}"],
                        env,
                    )
    for (kind, name), (_, _, _, disabled) in changes.items():
        if disabled:
            ipa([f"{kind}rule-enable", name], env)


def allow_all_enabled(env: dict[str, str]) -> bool:
    entry = ldap_entry(
        HBAC_BASE, ["ipaEnabledFlag"], env, scope="one", filter_string="(cn=allow_all)"
    )
    require(entry is not None, "The built-in allow_all rule is missing")
    return entry.get("ipaenabledflag") == ["TRUE"]


def test_hbac(env: dict[str, str]) -> None:
    cases = [
        (
            "nostradavid-adm",
            "ldap.example.invalid",
            "sshd",
            "hbac-platform-admin",
            True,
        ),
        (
            "poweremperor-adm",
            "pihole.example.invalid",
            "sudo",
            "hbac-platform-admin",
            True,
        ),
        ("admin", "ldap.example.invalid", "sshd", "hbac-admin-recovery", True),
        ("engi", "ldap.example.invalid", "sshd", "hbac-platform-admin", False),
        ("engi", "ldap.example.invalid", "login", "hbac-guest-admin", True),
        ("engi", "pihole.example.invalid", "sshd", "hbac-guest-admin", True),
        ("engi", "datavault.example.invalid", "sudo", "hbac-guest-admin", True),
        ("ldap_tester", "pihole.example.invalid", "login", "hbac-guest-admin", False),
    ]
    for user, host, service, rule, expected in cases:
        result = subprocess.run(  # noqa: S603 - Fixed test cases; arguments are not passed through a shell.
            [  # noqa: S607 - Supplied by the Nix shell.
                "ipa",
                "hbactest",
                f"--user={user}",
                f"--host={host}",
                f"--service={service}",
                f"--rules={rule}",
            ],
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )
        require(
            "Access granted: True" in result.stdout
            or "Access granted: False" in result.stdout,
            f"HBAC test could not run: {user} {result.stderr.strip()}",
        )
        actual = "Access granted: True" in result.stdout
        require(actual == expected, f"HBAC test failed: {user} {host} {service}")


def bootstrap_proxmox_reader(env: dict[str, str]) -> None:
    password_path = PROXMOX_READER_PASSWORD
    entry = ldap_entry(PROXMOX_READER_DN, ["uid", "description"], env)
    if entry and "Managed by OpenBao" in entry.get("description", []):
        print(
            "OpenBao owns proxmox-reader; reconcile its consumer instead of restoring a local password."
        )
        return
    if entry and not password_path.is_file():
        raise RuntimeError(
            "proxmox-reader exists, but its local password file is missing"
        )
    if not password_path.exists():
        password_path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
        password_path.parent.chmod(0o700)
        with os.fdopen(
            os.open(password_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w"
        ) as stream:
            stream.write(secrets.token_urlsafe(48))
    require(not password_path.is_symlink(), "Password file must not be a symlink")
    require(
        stat.S_IMODE(password_path.stat().st_mode) == 0o600,
        f"Password file must have mode 0600: {password_path}",
    )
    if not entry:
        password = password_path.read_text().strip()
        ldif = (
            f"dn: {PROXMOX_READER_DN}\n"
            "objectClass: account\nobjectClass: simpleSecurityObject\n"
            "uid: proxmox-reader\n"
            f"userPassword: {password}\n"
            "passwordExpirationTime: 20380119031407Z\nnsIdleTimeout: 0\n"
        )
        result = subprocess.run(  # noqa: S603 - Fixed command and host; LDIF goes through stdin.
            ["ldapadd", "-Q", "-Y", "GSSAPI", "-N", "-H", f"ldaps://{SERVER}"],  # noqa: S607 - Supplied by the Nix shell.
            input=ldif,
            text=True,
            capture_output=True,
            env=env,
            check=False,
        )
        if result.returncode:
            details = result.stderr.strip().splitlines()
            raise RuntimeError(
                details[-1] if details else "Could not create proxmox-reader"
            )
    command(
        [
            "ldapwhoami",
            "-x",
            "-H",
            f"ldaps://{SERVER}",
            "-D",
            PROXMOX_READER_DN,
            "-y",
            str(password_path),
        ],
        env,
    )
    for base, filter_string, expected_dn in (
        (
            USER_BASE,
            f"(&(uid=nostradavid)(memberOf=cn=grp-ro-monitor,{GROUP_BASE}))",
            f"uid=nostradavid,{USER_BASE}",
        ),
        (
            GROUP_BASE,
            "(&(cn=grp-ro-monitor)(objectClass=groupOfNames))",
            f"cn=grp-ro-monitor,{GROUP_BASE}",
        ),
    ):
        result = command(
            [
                "ldapsearch",
                "-x",
                "-LLL",
                "-H",
                f"ldaps://{SERVER}",
                "-D",
                PROXMOX_READER_DN,
                "-y",
                str(password_path),
                "-b",
                base,
                filter_string,
                "dn",
            ],
            env,
        )
        require(
            f"dn: {expected_dn}" in result.stdout.splitlines(),
            f"proxmox-reader cannot search {expected_dn}",
        )
    print(f"proxmox-reader works; password remains in {password_path}.")


def bootstrap_openbao(env: dict[str, str]) -> None:
    container = f"cn=sysaccounts,cn=etc,{DOMAIN}"
    rotator = f"uid=openbao-rotator,{container}"
    password_path = OPENBAO_ROTATOR_PASSWORD
    changes = []
    for name in (
        "openbao-rotator",
        "forgejo-reader",
        "proxmox-reader",
        "nextcloud-reader",
    ):
        dn = f"uid={name},{container}"
        entry = ldap_entry(dn, ["uid", "description"], env)
        if not entry:
            password = secrets.token_urlsafe(48)
            if name == "openbao-rotator":
                password_path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
                with os.fdopen(
                    os.open(password_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600),
                    "w",
                ) as stream:
                    stream.write(password)
            changes.append(
                f"dn: {dn}\nchangetype: add\nobjectClass: account\n"
                f"objectClass: simpleSecurityObject\nuid: {name}\nuserPassword: {password}\n"
                "description: Managed by OpenBao\npasswordExpirationTime: 20380119031407Z\nnsIdleTimeout: 0\n"
            )
        elif "Managed by OpenBao" not in entry.get("description", []):
            changes.append(
                f"dn: {dn}\nchangetype: modify\nadd: description\ndescription: Managed by OpenBao\n"
            )
    target = "(|(uid=openbao-rotator)(uid=forgejo-reader)(uid=proxmox-reader)(uid=nextcloud-reader))"
    acis = [
        f'(targetfilter="{target}")(targetattr="userPassword")(version 3.0; acl "OpenBao service password rotation"; allow (write) userdn="ldap:///{rotator}";)',
        f'(targetfilter="{target}")(targetattr="uid || objectClass")(version 3.0; acl "OpenBao service account lookup"; allow (read,search,compare) userdn="ldap:///{rotator}";)',
    ]
    existing = ldap_entry(container, ["aci"], env) or {}
    missing = [aci for aci in acis if aci not in existing.get("aci", [])]
    if missing:
        changes.append(
            f"dn: {container}\nchangetype: modify\nadd: aci\n"
            + "".join(f"aci: {aci}\n" for aci in missing)
        )
    if changes:
        result = subprocess.run(  # noqa: S603 - Fixed command and host; LDIF goes through stdin.
            ["ldapmodify", "-Q", "-Y", "GSSAPI", "-N", "-H", f"ldaps://{SERVER}"],  # noqa: S607 - Supplied by the Nix shell.
            input="\n".join(changes),
            text=True,
            capture_output=True,
            env=env,
            check=False,
        )
        require(
            result.returncode == 0,
            "Could not provision the restricted OpenBao directory account; no credentials are logged",
        )
    print("OpenBao may change only its own password and the selected bind passwords.")
    if password_path.exists():
        print(
            f"Initial rotator credential: {password_path}; never re-import it after OpenBao rotates it."
        )


def runtime_env(temp_dir: Path) -> dict[str, str]:
    (temp_dir / "default.conf").write_text(
        "[global]\n"
        f"host = {SERVER}\nserver = {SERVER}\n"
        "domain = example.invalid\nrealm = example.invalid\n"
        f"basedn = {DOMAIN}\nxmlrpc_uri = https://{SERVER}/ipa/xml\n"
    )
    (temp_dir / "ca.crt").symlink_to(CA)
    (temp_dir / "krb5.conf").write_text(
        "[libdefaults]\n"
        "default_realm = example.invalid\n"
        "dns_lookup_kdc = false\ndns_lookup_realm = false\nrdns = false\n"
        "udp_preference_limit = 1\n"
        "[realms]\nexample.invalid = {\n    kdc = ldap.example.invalid\n}\n"
        "[domain_realm]\n.example.invalid = example.invalid\n"
    )
    return os.environ | {
        "IPA_CONFDIR": str(temp_dir),
        "KRB5_CONFIG": str(temp_dir / "krb5.conf"),
        "KRB5CCNAME": f"FILE:{temp_dir / 'krb5cc'}",
        "LDAPTLS_CACERT": str(CA),
        "SSL_CERT_FILE": str(CA),
    }


# Keep the reconciliation and validation sequence explicit.
def main() -> None:  # noqa: C901, PLR0912
    if len(sys.argv) != 2 or sys.argv[1] not in {
        "validate",
        "plan",
        "apply",
        "check",
        "bootstrap-proxmox-reader",
        "bootstrap-openbao",
    }:
        raise SystemExit(
            "Usage: freeipa-policy.py {validate|plan|apply|check|bootstrap-proxmox-reader|bootstrap-openbao}"
        )
    known, groups, hostgroups, hbac, sudo_rules, enforce_hbac = policy_groups()
    if sys.argv[1] == "validate":
        print(
            f"Valid policy: {len(known)} accounts, {len(groups)} user groups, "
            f"{len(hostgroups)} hostgroups, {len(hbac)} HBAC rules, "
            f"{len(sudo_rules)} sudo rules."
        )
        return
    with tempfile.TemporaryDirectory(prefix="freeipa-policy-", dir="/tmp") as directory:
        env = runtime_env(Path(directory))
        print(
            "FreeIPA admin password is requested by Kerberos; it is not stored in Git.",
            flush=True,
        )
        subprocess.run(["kinit", "admin@example.invalid"], env=env, check=True)  # noqa: S607 - Supplied by the Nix shell.
        if sys.argv[1] == "bootstrap-proxmox-reader":
            bootstrap_proxmox_reader(env)
            return
        if sys.argv[1] == "bootstrap-openbao":
            bootstrap_openbao(env)
            return
        forgejo_emails = set()
        for user in sorted(known):
            entry = ldap_entry(f"uid={user},{USER_BASE}", ["uid", "mail"], env)
            if entry is None:
                raise RuntimeError(f"Policy account is missing from FreeIPA: {user}")
            if user in groups["grp-forgejo-user"]["members"]:
                email = entry.get("mail", [""])[0].lower()
                require(
                    email and email not in forgejo_emails,
                    f"Missing or duplicate Forgejo mail: {user}",
                )
                forgejo_emails.add(email)
        for hosts in hostgroups.values():
            for host in sorted(hosts):
                if ldap_entry(f"fqdn={host},{HOST_BASE}", ["fqdn"], env) is None:
                    raise RuntimeError(f"Policy host is missing from FreeIPA: {host}")
        group_changes = differences(groups, env)
        access_changes = access_differences(hostgroups, hbac, sudo_rules, env)
        drift = print_changes(group_changes) | print_access_changes(access_changes)
        if enforce_hbac and allow_all_enabled(env):
            print("- disable built-in HBAC rule allow_all")
            drift = True
        if not drift:
            print("FreeIPA policy matches Git.")
        if sys.argv[1] == "apply" and drift:
            apply_groups(groups, group_changes, env)
            apply_access(access_changes, env)
            if print_access_changes(
                access_differences(hostgroups, hbac, sudo_rules, env)
            ):
                raise RuntimeError(
                    "FreeIPA access rules still differ from Git after apply"
                )
            if enforce_hbac and allow_all_enabled(env):
                test_hbac(env)
                ipa(["hbacrule-disable", "allow_all"], env)
                require(not allow_all_enabled(env), "Could not disable allow_all")
            print("FreeIPA policy matches Git.")
        elif sys.argv[1] == "check" and drift:
            raise SystemExit(1)


if __name__ == "__main__":
    try:
        main()
    except (KeyError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"FreeIPA policy error: {error}") from error
