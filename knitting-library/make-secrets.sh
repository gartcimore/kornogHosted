#!/usr/bin/env bash
# Writes knitting-library/admin-password (git-ignored, mode 600): a random 32-character
# alphanumeric password for the first admin, without displaying it. An existing file is kept.
# Usage: knitting-library/make-secrets.sh
set -euo pipefail
umask 077
f="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/admin-password"
if [[ -s $f ]]; then echo "admin-password: already set, kept"; exit 0; fi
pw=$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32 || true)
[[ ${#pw} -eq 32 ]] || { echo "could not read random data" >&2; exit 1; }
printf '%s\n' "$pw" > "$f"
echo "admin-password: created ($f, mode $(stat -c %a "$f"))"
echo "Next: git secret add knitting-library/admin-password && git secret hide"
echo "      git add .gitsecret/paths/mapping.cfg knitting-library/admin-password.secret && git commit"
