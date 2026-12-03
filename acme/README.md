# ACME (Let's Encrypt)

Docker Compose setup for [acme.sh](https://github.com/acmesh-official/acme.sh) to issue and auto-renew Let's Encrypt certificates for `kornoglab.fr` using DNS-01 challenge via OVH API.

## Prerequisites

Create an OVH API token at <https://api.ovh.com/createToken/> with validity set to **Unlimited** (needed for automated renewal) and the following rights:

- `GET /domain/zone/*`
- `PUT /domain/zone/*`
- `POST /domain/zone/*`
- `DELETE /domain/zone/*`

## Setup

1. Copy `.env.sample` to `.env` and adjust paths if needed
2. Copy `acme.secrets.env.sample` to `acme.secrets.env` and fill in your OVH API credentials
3. Start the container:

```bash
docker compose up -d
```

On first start, the entrypoint script will automatically issue the certificate via DNS-01 challenge and install it to `./certs/`. A cron daemon then handles automatic renewal (every 60 days) and re-deploys the certs. To deploy the stack to Ymir with Ansible instead, see the `ymir_stack` role in [`ansible/README.md`](../ansible/README.md).

## DSM deploy on renewal

`acme.sh --cron` runs daily from crond with an empty environment. A deploy that depends on variables exported by `entrypoint.sh` therefore worked at container start and failed from cron with curl error 60 (TLS verification of DSM's self-signed certificate).

How it works now:

- `--install-cert` registers `deploy-dsm.sh` as `--reloadcmd`, which acme.sh runs after every successful renewal.
- `deploy-dsm.sh` calls `acme.sh --deploy --deploy-hook synology_dsm --insecure`. The `synology_dsm` hook saves `SYNO_USERNAME`, `SYNO_PASSWORD`, `SYNO_SCHEME`, `SYNO_HOSTNAME`, `SYNO_PORT`, `SYNO_CERTIFICATE` and `SYNO_CREATE` in the domain config (`_savedeployconf`) on the first successful deploy, so the cron run needs no environment.
- `--insecure` is not a hook variable and acme.sh never saves it (`SYNO_Insecure` does nothing). Giving it to `acme.sh --cron` would also disable TLS checks towards Let's Encrypt and OVH, so only the DSM call gets it. Trade-off: the LAN hop to DSM is not authenticated. Fixing that needs a certificate on DSM that matches the name used in `SYNO_HOSTNAME`; the wildcard does once DSM has it, so using `ymir.kornoglab.fr` there allows dropping `--insecure` later.
- `--deploy` also registers the hook for renewals (`Le_DeployHook`), which would run again from cron without `--insecure`. `deploy-dsm.sh` removes that line after each deploy.
- At start, the entrypoint logs whether `/certs/fullchain.pem` is identical to the issued certificate and prints both expiry dates (`OK:` or `WARNING:`). A failed DSM deploy at start logs a warning and the daemon still starts.

Check after a renewal: `docker logs acme-kornoglab` and `/acme.sh/kornoglab.fr_ecc/kornoglab.fr.conf` (has `Le_ReloadCmd`, `SAVED_SYNO_*`, no `Le_DeployHook`). Force a test: `docker exec acme-kornoglab acme.sh --renew -d kornoglab.fr --ecc --force` (counts towards Let's Encrypt rate limits; use sparingly), or run `docker exec acme-kornoglab sh /deploy-dsm.sh` for the deploy alone.

## Using the certs

The `./certs/` directory can be mounted as a volume in other containers that need TLS (Home Assistant, Nginx, etc.).

## Other hosts

This container issues the `*.kornoglab.fr` **wildcard** for the services fronted
by heimdall's Traefik and for Ymir's own DSM.

**drogo** (a separate LAN-only Synology) gets its **own** single-name cert for
`drogo.kornoglab.fr` instead — generated natively with acme.sh on drogo via OVH
DNS-01, not deployed from here and not using the wildcard (kept independent on
purpose). See [`drogo-cert.md`](drogo-cert.md) for the runbook.

## Files

| File | Purpose |
|------|---------|
| `docker-compose.yml` | Service definition |
| `entrypoint.sh` | Issue, install, check, deploy at start, then run crond |
| `deploy-dsm.sh` | DSM deploy at start and after each renewal (`--reloadcmd`) |
| `.env` | Host paths and general settings (gitignored) |
| `.env.sample` | Template for `.env` |
| `acme.secrets.env` | OVH API and DSM credentials (gitignored; `acme.secrets.env.secret` is the git-secret copy) |
| `acme.secrets.env.sample` | Template for `acme.secrets.env` |
