#!/usr/bin/env bash
# One script for everything Paperless needs, without ever displaying a secret:
#   postgres/db-passwords.env  adds PG_PASSWORD_PAPERLESS (database role, roles/postgres_server)
#   valkey/users.env           adds VALKEY_PASSWORD_PAPERLESS (broker ACL user, roles/valkey_server)
#   paperless/.env             PAPERLESS_SECRET_KEY, PAPERLESS_ADMIN_PASSWORD, PAPERLESS_DBPASS,
#                              PAPERLESS_REDIS (built from the two passwords above)
# All are git-ignored and written with mode 600. Existing keys are never changed:
# running it again only adds what is missing. Reveal the encrypted files first
# (`git secret reveal`), otherwise a fresh db-passwords.env would lack the other roles.
# Usage: paperless/make-secrets.sh        (run from anywhere)
set -euo pipefail
umask 077
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$here/.."
env_file="$here/.env"
pg_file="$root/postgres/db-passwords.env"
vk_file="$root/valkey/users.env"
valkey_host=valkey.kornoglab.fr

have() { [[ -f $1 ]] && grep -q "^$2=." "$1"; }
get() { sed -n "s/^$2=//p" "$1" | head -n 1; }
random() { LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c "$1" || true; }
add() { # file key value
  sed -i "/^$2=\$/d" "$1"
  printf '%s=%s\n' "$2" "$3" >> "$1"
}
newfile() { [[ -e $1 ]] || install -m 600 /dev/null "$1"; chmod 600 "$1"; }
# Creates key in file with a random value of the given length when missing.
ensure() { # file key length
  if have "$1" "$2"; then
    echo "$2: already set, kept"
  else
    local pw; pw=$(random "$3")
    [[ ${#pw} -eq $3 ]] || { echo "could not read random data" >&2; exit 1; }
    add "$1" "$2" "$pw"
    echo "$2: created"
  fi
}

# The existing role passwords must be revealed, or hide would later overwrite them.
[[ -f $pg_file || ! -f $root/postgres/db-passwords.env.secret ]] \
  || { echo "$pg_file is missing: run 'git secret reveal' first" >&2; exit 1; }
[[ -f $vk_file || ! -f $root/valkey/users.env.secret ]] \
  || { echo "$vk_file is missing: run 'git secret reveal' first" >&2; exit 1; }

"$root/postgres/make-secrets.sh" paperless
newfile "$vk_file"
ensure "$vk_file" VALKEY_PASSWORD_PAPERLESS 64

newfile "$env_file"
ensure "$env_file" PAPERLESS_SECRET_KEY 64
ensure "$env_file" PAPERLESS_ADMIN_PASSWORD 32
# Alphanumeric passwords need no URL escaping.
pg=$(get "$pg_file" PG_PASSWORD_PAPERLESS)
vk=$(get "$vk_file" VALKEY_PASSWORD_PAPERLESS)
[[ -n $pg && -n $vk ]] || { echo "a password is missing in $pg_file or $vk_file" >&2; exit 1; }
add "$env_file" PAPERLESS_DBPASS "$pg"
add "$env_file" PAPERLESS_REDIS "redis://paperless:${vk}@${valkey_host}:6379"
echo "PAPERLESS_DBPASS, PAPERLESS_REDIS: written from the two password files"

echo "Files: $env_file, $pg_file, $vk_file (mode $(stat -c %a "$env_file"), $(stat -c %a "$pg_file"), $(stat -c %a "$vk_file"))"
echo "Next: git secret add paperless/.env valkey/users.env postgres/db-passwords.env && git secret hide"
echo "      git add .gitsecret/paths/mapping.cfg paperless/.env.secret valkey/users.env.secret postgres/db-passwords.env.secret && git commit"
