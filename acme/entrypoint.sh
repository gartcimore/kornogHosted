#!/bin/sh
set -e

DOMAIN="kornoglab.fr"
CERT_DIR="/certs"
HOME_DIR="${LE_CONFIG_HOME:-/acme.sh}"

# Older versions of the synology_dsm hook read SYNO_Username etc. The current one
# reads upper case names. Accept both in acme.secrets.env.
for v in Username Password Scheme Hostname Port Certificate Create; do
  up="SYNO_$(echo "$v" | tr 'a-z' 'A-Z')"
  eval "old=\${SYNO_$v:-}; new=\${$up:-}"
  if [ -z "$new" ] && [ -n "$old" ]; then export "$up=$old"; fi
done

# Issue cert if not already done
if [ ! -f "${HOME_DIR}/${DOMAIN}_ecc/${DOMAIN}.cer" ]; then
  echo "No existing cert found, issuing new certificate..."
  acme.sh --set-default-ca --server letsencrypt
  acme.sh --issue --dns dns_ovh \
    -d "${DOMAIN}" \
    -d "*.${DOMAIN}"
fi

# Install certs to the shared volume. --reloadcmd runs after every renewal from
# cron, so DSM gets the renewed cert without the container env (deploy-dsm.sh).
echo "Installing certs to ${CERT_DIR}..."
acme.sh --install-cert -d "${DOMAIN}" \
  --cert-file "${CERT_DIR}/cert.pem" \
  --key-file "${CERT_DIR}/key.pem" \
  --fullchain-file "${CERT_DIR}/fullchain.pem" \
  --reloadcmd "sh /deploy-dsm.sh"

# Does the installed cert match the one acme.sh issued?
issued="${HOME_DIR}/${DOMAIN}_ecc/fullchain.cer"
[ -f "$issued" ] || issued="${HOME_DIR}/${DOMAIN}/fullchain.cer"
enddate() { openssl x509 -in "$1" -noout -enddate | sed 's/^notAfter=//'; }
if [ -f "$issued" ] && [ -f "${CERT_DIR}/fullchain.pem" ]; then
  if cmp -s "$issued" "${CERT_DIR}/fullchain.pem"; then
    echo "OK: ${CERT_DIR}/fullchain.pem matches the issued cert, expires $(enddate "${CERT_DIR}/fullchain.pem")"
  else
    echo "WARNING: ${CERT_DIR}/fullchain.pem (expires $(enddate "${CERT_DIR}/fullchain.pem")) differs from the issued cert (expires $(enddate "$issued"))"
  fi
else
  echo "WARNING: cannot compare certs: missing ${issued} or ${CERT_DIR}/fullchain.pem"
fi

# Deploy to Synology DSM now. A failure must not stop the daemon: renewal still works.
echo "Deploying cert to Synology DSM..."
sh /deploy-dsm.sh || echo "WARNING: DSM deploy failed, see the log above"

# Start the daemon (handles auto-renewal; deploy-dsm.sh is the renewal reloadcmd)
echo "Starting acme.sh daemon..."
exec crond -f
