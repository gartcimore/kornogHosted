#!/bin/sh
# Deploys the certificate to Synology DSM. Used two ways:
#   - entrypoint.sh calls it at container start (SYNO_* come from the container env);
#   - acme.sh runs it as the --reloadcmd after every renewal, from cron, where
#     the container env is gone. SYNO_* then come from the values acme.sh saved in
#     the domain config on the first successful deploy (_savedeployconf).
# --insecure is added here, for this one call only: acme.sh never saves it, and
# passing it to the whole cron run would also turn off TLS checks towards
# Let's Encrypt and OVH. DSM serves a self-signed certificate on a LAN IP.
set -eu

DOMAIN="${ACME_DOMAIN:-kornoglab.fr}"
HOME_DIR="${LE_CONFIG_HOME:-/acme.sh}"
ACME="$(command -v acme.sh || echo /root/.acme.sh/acme.sh)"

"$ACME" --config-home "$HOME_DIR" --deploy -d "$DOMAIN" \
  --deploy-hook synology_dsm --insecure

# --deploy registers the hook for renewals, where it would run from cron without
# --insecure and fail with curl error 60. This script is the renewal deploy
# (reloadcmd), so drop the registration. The saved SYNO_* values stay.
for conf in "$HOME_DIR/${DOMAIN}_ecc/${DOMAIN}.conf" "$HOME_DIR/${DOMAIN}/${DOMAIN}.conf"; do
  [ -f "$conf" ] && sed -i '/^Le_DeployHook=/d' "$conf"
done
exit 0
