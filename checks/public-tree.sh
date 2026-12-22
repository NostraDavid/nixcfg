#!/usr/bin/env bash
# Check the index, including staged versions of partially edited files.
set -eu
cd "$(git rev-parse --show-toplevel)"
net='(^|[^0-9.])(10\.[0-9]{1,3}|192\.168|172\.(1[6-9]|2[0-9]|3[01]))(\.[0-9]{1,3}){2}([^0-9.]|$)'
names='[[:alnum:]-]+\.(empire|home\.arpa)([^[:alnum:]_-]|$)|prd-(svc|app|data)-[[:alnum:]-]+'
keys='-----BEGIN ([A-Z0-9 ]+ )?PRIVATE KEY-----'
if git grep --cached -ilE -e "$net" -e "$names" -e "$keys" --; then
    echo "Internal address, host or private key marker in the public index" >&2
    exit 1
else
    status=$?
    if [ "$status" != 1 ]; then exit "$status"; fi
fi
git ls-files -z | while IFS= read -r -d '' path; do
    case "$path" in
        infra/*|hosts/virtual/*|certs/*|*/certs/*.crt|*/ssh_host_*_key*|*.tfstate|*.tfstate.*)
            echo "Private infrastructure path: $path" >&2
            exit 1 ;;
    esac
done
