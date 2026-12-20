#!/usr/bin/env bash
# Creates matrix/.env (registration token for Tuwunel) without ever displaying it.
# Git-ignored, mode 600. An existing token is kept.
# Usage: matrix/make-secrets.sh        (run from anywhere)
set -euo pipefail
umask 077
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
env_file="$here/.env"

have() { [[ -f $1 ]] && grep -q "^$2=." "$1"; }
random() { LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c "$1" || true; }

[[ -e $env_file ]] || install -m 600 /dev/null "$env_file"
chmod 600 "$env_file"
if have "$env_file" TUWUNEL_REGISTRATION__TOKEN; then
  echo "TUWUNEL_REGISTRATION__TOKEN: already set, kept"
else
  tok=$(random 32)
  [[ ${#tok} -eq 32 ]] || { echo "could not read random data" >&2; exit 1; }
  printf 'TUWUNEL_REGISTRATION__TOKEN=%s\n' "$tok" >> "$env_file"
  echo "TUWUNEL_REGISTRATION__TOKEN: created"
fi
echo "File: $env_file (mode $(stat -c %a "$env_file"))"
echo "Next: git secret add matrix/.env && git secret hide"
echo "      git add .gitsecret/paths/mapping.cfg matrix/.env.secret && git commit"
