#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 || ($# -eq 1 && $1 != --check) ]]; then
    echo 'Usage: forgejo-ldap-bootstrap.sh [--check]' >&2
    exit 2
fi

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
ca_cert="$repo_root/certs/freeipa.crt"
ldap_url='ldaps://ldap.example.invalid'
users_base='cn=users,cn=accounts,dc=example-net,dc=empire'
group_dn='cn=grp-forgejo-user,cn=groups,cn=accounts,dc=example-net,dc=empire'
admin_group_dn='cn=grp-forgejo-admin,cn=groups,cn=accounts,dc=example-net,dc=empire'
bind_dn='uid=forgejo-reader,cn=sysaccounts,cn=etc,dc=example-net,dc=empire'
forgejo_target='david@192.0.2.110'
secret_path='/srv/forgejo/ldap-bind-password'

for required_command in ldapadd ldapsearch ldapwhoami openssl ssh; do
    command -v "$required_command" >/dev/null || {
        echo "Ontbrekend commando: $required_command" >&2
        exit 1
    }
done

export LDAPTLS_CACERT="$ca_cert"
group_result=$(ldapsearch -x -LLL -H "$ldap_url" -s base -b "$group_dn" '(objectClass=*)' dn)
if ! grep -Fxq "dn: $group_dn" <<<"$group_result"; then
    echo "FreeIPA-groep ontbreekt: $group_dn" >&2
    exit 1
fi
admin_group_result=$(ldapsearch -x -LLL -H "$ldap_url" -s base -b "$admin_group_dn" '(objectClass=*)' dn)
if ! grep -Fxq "dn: $admin_group_dn" <<<"$admin_group_result"; then
    echo "FreeIPA-beheergroep ontbreekt: $admin_group_dn" >&2
    exit 1
fi
ssh -o BatchMode=yes "$forgejo_target" \
    'mountpoint -q /srv/forgejo && systemctl is-active --quiet forgejo'

if [[ ${1:-} == --check ]]; then
    echo 'FreeIPA LDAPS, Forgejo en de toegangsgroep zijn bereikbaar.'
    exit 0
fi

if ssh -o BatchMode=yes "$forgejo_target" 'sudo test -s /srv/forgejo/openbao-consumer/credentials.json'; then
    ssh -o BatchMode=yes "$forgejo_target" 'sudo systemctl start openbao-consumer.service'
    echo 'OpenBao beheert dit bindwachtwoord; de actuele waarde is opnieuw toegepast.'
    exit 0
fi

umask 077
temp_dir=$(mktemp -d /tmp/forgejo-ldap.XXXXXXXXXX)
trap 'rm -rf "$temp_dir"' EXIT
password_file="$temp_dir/ldap-bind-password"

if ssh -o BatchMode=yes "$forgejo_target" "sudo test -s $secret_path"; then
    ssh -o BatchMode=yes "$forgejo_target" "sudo cat $secret_path" | tr -d '\n' >"$password_file"
else
    openssl rand -base64 48 | tr -d '\n' >"$password_file"
    ssh -o BatchMode=yes "$forgejo_target" \
        "sudo install -m 0600 -o forgejo -g forgejo /dev/stdin $secret_path" \
        <"$password_file"
fi

if [[ $(wc -c <"$password_file") -lt 48 ]]; then
    echo 'Het opgeslagen bindwachtwoord is onvolledig.' >&2
    exit 1
fi

if ! ldapwhoami -x -H "$ldap_url" -D "$bind_dn" -y "$password_file" >/dev/null 2>&1; then
    command -v kinit >/dev/null || {
        echo 'Ontbrekend commando: kinit' >&2
        exit 1
    }
    export KRB5_CONFIG="$temp_dir/krb5.conf"
    export KRB5CCNAME="FILE:$temp_dir/krb5cc"
    cat >"$KRB5_CONFIG" <<'EOF'
[libdefaults]
    default_realm = example.invalid
    dns_lookup_kdc = false
    dns_lookup_realm = false
    rdns = false
    udp_preference_limit = 1

[realms]
    example.invalid = {
        kdc = ldap.example.invalid
    }

[domain_realm]
    .example.invalid = example.invalid
    example.invalid = example.invalid
EOF
    cat >"$temp_dir/forgejo-reader.ldif" <<EOF
dn: $bind_dn
changetype: add
objectClass: account
objectClass: simpleSecurityObject
uid: forgejo-reader
userPassword: $(tr -d '\n' <"$password_file")
passwordExpirationTime: 20380119031407Z
nsIdleTimeout: 0
EOF
    echo 'Voer nu zelf het FreeIPA admin-wachtwoord in bij de Kerberos-prompt.'
    kinit admin@example.invalid
    ldapwhoami -Q -Y GSSAPI -N -H "$ldap_url" >/dev/null
    ldapadd -Q -Y GSSAPI -N -H "$ldap_url" -f "$temp_dir/forgejo-reader.ldif"
fi

ldapwhoami -x -H "$ldap_url" -D "$bind_dn" -y "$password_file" >/dev/null
allowed_filter="(&(uid=nostradavid)(memberOf=$group_dn))"
allowed_result=$(ldapsearch -x -LLL -H "$ldap_url" -D "$bind_dn" -y "$password_file" \
    -b "$users_base" "$allowed_filter" dn mail)
if ! grep -Fxq "dn: uid=nostradavid,$users_base" <<<"$allowed_result"; then
    echo 'Het bindaccount kan nostradavid niet via de Forgejo-groep vinden.' >&2
    exit 1
fi
if ! grep -Eq '^mail: .+' <<<"$allowed_result"; then
    echo 'Het bindaccount kan het e-mailadres van nostradavid niet lezen.' >&2
    exit 1
fi

for admin_uid in nostradavid-adm poweremperor-adm; do
    admin_filter="(&(uid=$admin_uid)(memberOf=$group_dn)(memberOf=$admin_group_dn))"
    admin_result=$(ldapsearch -x -LLL -H "$ldap_url" -D "$bind_dn" -y "$password_file" \
        -b "$users_base" "$admin_filter" dn mail)
    if ! grep -Fxq "dn: uid=$admin_uid,$users_base" <<<"$admin_result" ||
        ! grep -Eq '^mail: .+' <<<"$admin_result"; then
        echo "Forgejo-beheerdersaccount is niet bereikbaar via LDAP: $admin_uid" >&2
        exit 1
    fi
done

denied_filter="(&(uid=mediacenter)(memberOf=$group_dn))"
denied_user=$(ldapsearch -x -LLL -H "$ldap_url" -D "$bind_dn" -y "$password_file" \
    -s base -b "uid=mediacenter,$users_base" '(objectClass=*)' dn)
if ! grep -Fxq "dn: uid=mediacenter,$users_base" <<<"$denied_user"; then
    echo 'Kan de negatieve controle met mediacenter niet uitvoeren.' >&2
    exit 1
fi
denied_result=$(ldapsearch -x -LLL -H "$ldap_url" -D "$bind_dn" -y "$password_file" \
    -b "$users_base" "$denied_filter" dn)
if grep -q '^dn:' <<<"$denied_result"; then
    echo 'mediacenter staat onverwacht in de Forgejo-groep.' >&2
    exit 1
fi

ssh -o BatchMode=yes "$forgejo_target" 'sudo -u forgejo bash -s' \
    <"$repo_root/scripts/forgejo-ldap-configure.sh"
ssh -o BatchMode=yes "$forgejo_target" \
    'sudo systemctl restart forgejo && systemctl is-active --quiet forgejo'
echo 'FreeIPA-aanmeldbron geconfigureerd. Test nu het inloggen als nostradavid.'
