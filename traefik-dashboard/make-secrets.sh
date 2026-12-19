#!/usr/bin/env bash
# Creates the login of the Traefik dashboard (https://traefik.kornoglab.fr), without
# ever displaying the password or the hash:
#   traefik-dashboard/dashboard.secrets.env  user and random password (plaintext, for you)
#   traefik-dashboard/users                  htpasswd file (bcrypt), read by Traefik's basicAuth
# Both are git-ignored and written with mode 600. If the password already exists it is
# kept and only the users file is rebuilt; use --rotate to generate a new password.
# bcrypt comes from `htpasswd` (apache2-utils), else python3 `bcrypt`, else a throwaway
# `httpd` container (docker or podman).
# Usage: traefik-dashboard/make-secrets.sh [--rotate]
set -euo pipefail
umask 077
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
env_file="$here/dashboard.secrets.env"
users_file="$here/users"
user=gart

have() { [[ -f $1 ]] && grep -q "^$2=." "$1"; }
random() { LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c "$1" || true; }

if [[ ${1:-} == --rotate ]]; then rm -f "$env_file"; fi
if ! have "$env_file" TRAEFIK_DASHBOARD_PASSWORD; then
  pw=$(random 32)
  [[ ${#pw} -eq 32 ]] || { echo "could not read random data" >&2; exit 1; }
  printf 'TRAEFIK_DASHBOARD_USER=%s\nTRAEFIK_DASHBOARD_PASSWORD=%s\n' "$user" "$pw" > "$env_file"
  echo "password: created"
else
  echo "password: already set, kept"
fi
chmod 600 "$env_file"
user=$(sed -n 's/^TRAEFIK_DASHBOARD_USER=//p' "$env_file" | head -n 1)
pw=$(sed -n 's/^TRAEFIK_DASHBOARD_PASSWORD=//p' "$env_file" | head -n 1)

# The password goes in through stdin or the environment, never on a command line.
if command -v htpasswd > /dev/null; then
  hash=$(printf '%s' "$pw" | htpasswd -niB "$user" | cut -d: -f2-)
elif python3 -c 'import bcrypt' 2> /dev/null; then
  hash=$(PW="$pw" python3 -c 'import bcrypt,os;print(bcrypt.hashpw(os.environ["PW"].encode(),bcrypt.gensalt(12)).decode().replace("$2b$","$2y$",1))')
else
  engine=$(command -v docker || command -v podman) || { echo "need htpasswd, python3 bcrypt, docker or podman" >&2; exit 1; }
  hash=$(printf '%s' "$pw" | "$engine" run --rm -i docker.io/library/httpd:2-alpine htpasswd -niB "$user" | cut -d: -f2-)
fi
[[ $hash == '$2'* ]] || { echo "no bcrypt hash produced" >&2; exit 1; }
printf '%s:%s\n' "$user" "$hash" > "$users_file"
chmod 600 "$users_file"
echo "users file: written"
echo "Next: git secret add traefik-dashboard/dashboard.secrets.env traefik-dashboard/users && git secret hide -m"
echo "      git add .gitsecret/paths/mapping.cfg traefik-dashboard/*.secret && git commit"
