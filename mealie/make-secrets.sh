#!/usr/bin/env bash
# One script for everything Mealie needs, without ever displaying a secret:
#   postgres/db-passwords.env  adds PG_PASSWORD_MEALIE (database role, roles/postgres_server)
#   mealie/.env                POSTGRES_URL_OVERRIDE (built from that password)
# Both are git-ignored and written with mode 600. Existing keys of db-passwords.env are
# never changed. mealie/.env is rewritten from the password every run. Reveal the
# encrypted file first (`git secret reveal -f postgres/db-passwords.env.secret`), otherwise a
# fresh db-passwords.env would lack the other roles.
# Usage: mealie/make-secrets.sh        (run from anywhere)
set -euo pipefail
umask 077
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$here/.."
env_file="$here/.env"
pg_file="$root/postgres/db-passwords.env"

get() { sed -n "s/^$2=//p" "$1" | head -n 1; }

[[ -f $pg_file || ! -f $root/postgres/db-passwords.env.secret ]] \
  || { echo "$pg_file is missing: reveal it first (see the header)" >&2; exit 1; }

"$root/postgres/make-secrets.sh" mealie
# Alphanumeric password: no URL escaping needed.
pg=$(get "$pg_file" PG_PASSWORD_MEALIE)
[[ -n $pg ]] || { echo "PG_PASSWORD_MEALIE is missing in $pg_file" >&2; exit 1; }
install -m 600 /dev/null "$env_file"
printf 'POSTGRES_URL_OVERRIDE=postgresql://mealie:%s@db.kornoglab.fr:5432/mealie?sslmode=verify-full&sslrootcert=/etc/ssl/certs/ca-certificates.crt\n' "$pg" > "$env_file"
echo "POSTGRES_URL_OVERRIDE: written from PG_PASSWORD_MEALIE"
echo "Files: $env_file, $pg_file (mode $(stat -c %a "$env_file"), $(stat -c %a "$pg_file"))"
echo "Next: git secret add mealie/.env postgres/db-passwords.env && git secret hide"
echo "      git add .gitsecret/paths/mapping.cfg mealie/.env.secret postgres/db-passwords.env.secret && git commit"
