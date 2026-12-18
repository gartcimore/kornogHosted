#!/usr/bin/env bash
# Creates the secret files of the monitoring stack, without ever displaying a secret:
#   monitoring/.env     Grafana admin password and secret key (random), and the Discord
#                       webhook URL copied from nut/discord.env, and the PostgreSQL
#                       monitoring password copied from postgres/db-passwords.env
#   monitoring/pve.env  the Proxmox API token of the read-only user (asked for, hidden)
# Both are git-ignored and written with mode 600. Existing keys are never changed:
# running it again only adds what is missing.
# Usage: monitoring/make-secrets.sh        (run from anywhere, needs nut/discord.env)
set -euo pipefail
umask 077
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
env_file="$here/.env"
pve_file="$here/pve.env"
discord_file="$here/../nut/discord.env"
pg_file="$here/../postgres/db-passwords.env"
vk_file="$here/../valkey/users.env"

have() { [[ -f $1 ]] && grep -q "^$2=." "$1"; }
random() { LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c "$1" || true; }
add() { # file key value
  sed -i "/^$2=\$/d" "$1"
  printf '%s=%s\n' "$2" "$3" >> "$1"
}

[[ -e $env_file ]] || install -m 600 /dev/null "$env_file"
chmod 600 "$env_file"
for key in GF_SECURITY_ADMIN_PASSWORD GF_SECURITY_SECRET_KEY; do
  if have "$env_file" "$key"; then
    echo "$key: already set, kept"
  else
    pw=$(random 48)
    [[ ${#pw} -eq 48 ]] || { echo "could not read random data" >&2; exit 1; }
    add "$env_file" "$key" "$pw"
    echo "$key: created"
  fi
done

if have "$env_file" DISCORD_WEBHOOK_URL; then
  echo "DISCORD_WEBHOOK_URL: already set, kept"
else
  [[ -r $discord_file ]] || { echo "$discord_file not found (git secret reveal, or create it from nut/discord.env.sample)" >&2; exit 1; }
  url=$(sed -n 's/^DISCORD_WEBHOOK_URL=//p' "$discord_file" | head -n 1)
  [[ -n $url ]] || { echo "no DISCORD_WEBHOOK_URL in $discord_file" >&2; exit 1; }
  add "$env_file" DISCORD_WEBHOOK_URL "$url"
  echo "DISCORD_WEBHOOK_URL: copied from nut/discord.env"
fi

# Password of the PostgreSQL role `monitoring` (postgres_exporter and the Grafana
# datasource). The source of truth is postgres/db-passwords.env, which the db guest
# uses to set the role: created there if missing, then copied here.
if have "$env_file" PG_MONITORING_PASSWORD; then
  echo "PG_MONITORING_PASSWORD: already set, kept"
else
  "$here/../postgres/make-secrets.sh" --file "$pg_file" monitoring > /dev/null
  pw=$(sed -n 's/^PG_PASSWORD_MONITORING=//p' "$pg_file" | head -n 1)
  [[ -n $pw ]] || { echo "no PG_PASSWORD_MONITORING in $pg_file" >&2; exit 1; }
  add "$env_file" PG_MONITORING_PASSWORD "$pw"
  echo "PG_MONITORING_PASSWORD: copied from postgres/db-passwords.env"
fi

# Password of the Valkey ACL user `monitoring` (redis_exporter). The source of truth is
# valkey/users.env, which the valkey guest uses to set the user (roles/valkey_server).
if have "$env_file" REDIS_MONITORING_PASSWORD; then
  echo "REDIS_MONITORING_PASSWORD: already set, kept"
else
  [[ -f $vk_file || ! -f $vk_file.secret ]] || { echo "$vk_file is missing: run 'git secret reveal' first" >&2; exit 1; }
  [[ -e $vk_file ]] || install -m 600 /dev/null "$vk_file"
  chmod 600 "$vk_file"
  if ! have "$vk_file" VALKEY_PASSWORD_MONITORING; then
    pw=$(random 64)
    [[ ${#pw} -eq 64 ]] || { echo "could not read random data" >&2; exit 1; }
    add "$vk_file" VALKEY_PASSWORD_MONITORING "$pw"
  fi
  add "$env_file" REDIS_MONITORING_PASSWORD "$(sed -n 's/^VALKEY_PASSWORD_MONITORING=//p' "$vk_file" | head -n 1)"
  echo "REDIS_MONITORING_PASSWORD: copied from valkey/users.env"
fi

# SNMPv3 passwords (user `monitoring`) for snmp_exporter. The same two values go into
# DSM on each NAS (docs/monitoring.md, "SNMP on the NAS units").
for key in SNMP_AUTH_PASSWORD SNMP_PRIV_PASSWORD; do
  if have "$env_file" "$key"; then
    echo "$key: already set, kept"
  else
    pw=$(random 32)
    [[ ${#pw} -eq 32 ]] || { echo "could not read random data" >&2; exit 1; }
    add "$env_file" "$key" "$pw"
    echo "$key: created"
  fi
done

[[ -e $pve_file ]] || install -m 600 /dev/null "$pve_file"
chmod 600 "$pve_file"
if have "$pve_file" PVE_TOKEN_VALUE && have "$pve_file" PVE_USER && have "$pve_file" PVE_TOKEN_NAME; then
  echo "pve.env: already complete, kept"
else
  [[ -t 0 ]] || { echo "pve.env is incomplete and there is no terminal to ask for the token" >&2; exit 1; }
  read -rp "Proxmox user of the token [monitoring@pve]: " user
  read -rp "Token name [prometheus]: " name
  read -rsp "Token value (hidden): " value; echo
  [[ -n $value ]] || { echo "empty token value" >&2; exit 1; }
  add "$pve_file" PVE_USER "${user:-monitoring@pve}"
  add "$pve_file" PVE_TOKEN_NAME "${name:-prometheus}"
  add "$pve_file" PVE_TOKEN_VALUE "$value"
  # Proxmox presents its own certificate on the IP address. Set to true once the
  # exporter reaches it under a name the certificate covers.
  add "$pve_file" PVE_VERIFY_SSL false
  echo "pve.env: written"
fi

echo "Files: $env_file, $pve_file (mode $(stat -c %a "$env_file") and $(stat -c %a "$pve_file"))"
echo "Next: git secret add monitoring/.env monitoring/pve.env valkey/users.env && git secret hide"
echo "      git add .gitsecret/paths/mapping.cfg monitoring/.env.secret monitoring/pve.env.secret && git commit"
