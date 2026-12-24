#!/usr/bin/env bash
# One script for everything Yarnl needs, without ever displaying a secret:
#   postgres/db-passwords.env  adds PG_PASSWORD_YARNL (database role, roles/postgres_server)
#   yarnl/.env                 POSTGRES_PASSWORD (same value) and ADMIN_PASSWORD (random, kept if set)
# Both are git-ignored, mode 600. Existing keys are never changed. Reveal the encrypted
# file first (`SECRETS_GPG_COMMAND=/usr/bin/gpg git secret reveal -f postgres/db-passwords.env.secret`).
# Usage: yarnl/make-secrets.sh        (run from anywhere)
set -euo pipefail
umask 077
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$here/.."
env_file="$here/.env"
pg_file="$root/postgres/db-passwords.env"

get() { sed -n "s/^$2=//p" "$1" | head -n 1; }

[[ -f $pg_file || ! -f $root/postgres/db-passwords.env.secret ]] \
  || { echo "$pg_file is missing: reveal it first (see the header)" >&2; exit 1; }

"$root/postgres/make-secrets.sh" yarnl
pg=$(get "$pg_file" PG_PASSWORD_YARNL)
[[ -n $pg ]] || { echo "PG_PASSWORD_YARNL is missing in $pg_file" >&2; exit 1; }
admin=""
[[ ! -f $env_file ]] || admin=$(get "$env_file" ADMIN_PASSWORD)
if [[ -z $admin ]]; then
  admin=$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32 || true)
  [[ ${#admin} -eq 32 ]] || { echo "could not read random data" >&2; exit 1; }
fi
install -m 600 /dev/null "$env_file"
printf 'POSTGRES_PASSWORD=%s\nADMIN_PASSWORD=%s\n' "$pg" "$admin" > "$env_file"
echo "yarnl/.env: written (mode $(stat -c %a "$env_file"))"
echo "Next: git secret add yarnl/.env postgres/db-passwords.env && git secret hide"
echo "      git add .gitsecret/paths/mapping.cfg yarnl/.env.secret postgres/db-passwords.env.secret && git commit"
