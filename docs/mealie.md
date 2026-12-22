# Mealie recipe manager: plan and runbook

**Status (2026-12-22): written and checked offline. Nothing is applied.** Steps marked [OWNER] are yours (the `-K` play needs orisa's sudo password). LAN and VPN only: no public DNS, no port forward.

## 0. Versions and upstream facts

Read on 2026-12-22. Re-check before applying.

| Part | Pin | Source |
|---|---|---|
| Mealie | `ghcr.io/mealie-recipes/mealie:v3.33.0@sha256:43e341f29ce3929e90ba3492e6f72046793bb18833d81138b0b0149903882392` (index digest read from ghcr.io, released 2026-12-12). 3.33.0 replaces `orjson` after published advisories, so do not pin older | [release](https://github.com/mealie-recipes/mealie/releases/tag/v3.33.0) |

- **Database:** `DB_ENGINE=postgres`. SSL options have no variable of their own. `POSTGRES_URL_OVERRIDE` takes a full URL (`postgresql://...`, rewritten to `postgresql+psycopg2://`), so `?sslmode=verify-full&sslrootcert=/etc/ssl/certs/ca-certificates.crt` goes in the query string. Sources: [backend config](https://mealie.io/documentation/getting-started/installation/backend-config/) and `mealie/core/settings/db_providers.py` at v3.33.0. The driver is `psycopg2-binary` 2.9.13 (bundled libpq). The password is alphanumeric, so no URL escaping is needed.
- **Signup:** `ALLOW_SIGNUP=false` is the default since 1.4.0 and is set explicitly. `API_DOCS=false` hides the API docs page.
- **Memory:** upstream recommends a container memory limit (docs example 1000M) because Python keeps memory it does not need. Set to 900M here. One uvicorn worker (default).
- **Data:** `/app/data` holds recipe images, assets and Mealie's own backups (`data/backups`). Docker volume on the guest disk.
- **Image base:** `python:3.14-slim` with a `HEALTHCHECK`. `PUID`/`PGID` default to 911, set to 1000 as on the other guests.
- **Upgrades:** pin a version and read the release notes first (upstream advice). Renovate `includePaths` now covers `mealie/**`. Mealie migrates its schema on start, so take a vzdump and a Mealie backup (admin, Backups) before a minor or major update. A major PostgreSQL upgrade on `db` needs manual steps upstream.
- **Optional, not enabled:** SMTP, OIDC (Authelia is not running yet), LDAP.

## 1. Decisions (defaults, override if you want)

| Item | Value | Why |
|---|---|---|
| Guest | `mealie`, VMID `132`, `192.168.0.32` | Convention VMID = 1 + last octet. `.32` is in no inventory row, no UniFi client (online or offline) and no reservation, and ping gets no answer (2026-12-22). `.33` is pachimari |
| Size | 1 core, 1280 MB RAM, 256 MB swap, 8 GB disk | Host memory is tight. Mealie idles at a few hundred MB, plus Docker and Alloy. Container capped at 900M. Raise after a week of Grafana data |
| Start order | 3 | After `rproxy` and `db` (1) |
| Hostname | `recipes.kornoglab.fr` (owner decision) through Traefik, middleware `lan-vpn` (LAN and WireGuard "Asphodel") | Same as Matrix. No redirect from `mealie.kornoglab.fr` (skipped: it needs a second UniFi record) |
| Database | role and database `mealie` on `db`, client `192.168.0.32`, TLS `verify-full` | Same as Paperless. The wildcard Let's Encrypt certificate covers `db.kornoglab.fr` |
| Secrets | `PG_PASSWORD_MEALIE` in `postgres/db-passwords.env`, `mealie/.env` holds the URL. Both git-secret | `mealie/make-secrets.sh` creates them without printing |
| Mounts | none | Everything is on the guest disk, so vzdump covers it |

## 2. Files

| File | Role |
|---|---|
| `ansible/host_vars/mealie.yml`, `ansible/inventory/hosts.yml` | Guest definition and stacks (`mealie`, `alloy`) |
| `ansible/host_vars/db.yml` | `mealie` role and database, client `.32` |
| `mealie/docker-compose.yml`, `.env.sample`, `make-secrets.sh` | The stack and its secret |
| `rproxy/traefik/dynamic/routes-mealie.yml` | Route, `lan-vpn` (defined in `routes-matrix.yml`) |
| `monitoring/prometheus/prometheus.yml` | Node metrics of `.32` and the blackbox probe of `https://recipes.kornoglab.fr`. The existing alerts `web-probe-failed` and certificate expiry cover it, and Alloy ships the container logs |
| `renovate.json`, `.gitignore`, `docs/ip-inventory.md`, `README.md` | Renovate path, plaintext ignore, address row, index |

## 3. Owner steps, in order

All from `ansible/` in your clone, on branch `feat/mealie` (or `main` after the merge).

1. [OWNER] UniFi: local DNS A record `recipes.kornoglab.fr` to `192.168.0.21` (Traefik), like the other web names.
2. [OWNER] Secrets (one YubiKey PIN, reveals only the file needed):
   ```bash
   SECRETS_GPG_COMMAND=/usr/bin/gpg git secret reveal -f postgres/db-passwords.env.secret
   mealie/make-secrets.sh
   git secret add mealie/.env postgres/db-passwords.env
   git secret hide
   git add .gitsecret/paths/mapping.cfg mealie/.env.secret postgres/db-passwords.env.secret
   git commit -m "mealie: secrets"
   ```
   The plain `mealie/.env` and `postgres/db-passwords.env` stay in place (git-ignored) for the playbook. `nut/discord.env` must be revealed as for any `--tags postgres` run.
3. [OWNER] Database role (adds the role, the database and the `pg_hba` line):
   ```bash
   ansible-playbook site.yml --limit db --tags postgres --check --diff
   ansible-playbook site.yml --limit db --tags postgres
   ```
4. [OWNER] Create the guest and deploy (`-K` is orisa's sudo password; the limit creates only `mealie`):
   ```bash
   ansible-playbook site.yml -K --limit orisa,mealie --check
   ansible-playbook site.yml -K --limit orisa,mealie
   ```
   Add `-e compose_stack_autostart=false` to create the guest without starting Mealie.
5. Route and metrics:
   ```bash
   ansible-playbook site.yml --limit rproxy --tags stacks
   ansible-playbook site.yml --limit monitoring --tags stacks
   ```
6. [OWNER] First login at `https://recipes.kornoglab.fr`: Mealie's default admin is `changeme@example.com` / `MyPassword` ([upstream docs](https://mealie.io/documentation/getting-started/first-steps/first-steps/)). Create your own admin user, then delete or disable the default one at once.

## 4. Verification

1. `systemctl status mealie` and `docker logs mealie` on `192.168.0.32`: migrations ran, no SSL or connection error. If the certificate fails to verify, check that `/etc/ssl/certs` exists in the image, or fall back to `sslmode=require` in `mealie/.env` and note it here.
2. On `db`: `ss -tn | grep 192.168.0.32` shows the connection, and the `ssl` column of `pg_stat_ssl` is `t` for the `mealie` session.
3. `https://recipes.kornoglab.fr` loads with a valid certificate from the LAN and over the VPN, and answers 403 from another network (`lan-vpn`).
4. Signup is closed: the login page has no register link.
5. Import a recipe from a URL, run `systemctl restart mealie`, check the recipe is still there.
6. Grafana: node `mealie` in Nodes, `https://recipes.kornoglab.fr` green in the probes, `mealie` container logs in Docker logs.
7. In Mealie (admin, Backups) create a backup once and check it is written.

## 5. Backups

- **Guest:** the nightly vzdump job (02:00, all guests, `ymir-backup`, see [orisa-proxmox-setup.md](orisa-proxmox-setup.md)) is documented as "all guests", so VMID 132 is covered once it exists. Not verified: `gart` cannot read `/etc/pve` on orisa. Check in the Proxmox UI that the job is not a fixed VMID list, and that the first run after creation succeeded.
- **Database:** `pg-backup` (03:30, `db`) dumps every database listed in `postgres_server_services`, so `mealie` is included once the entry is applied.
- **Mealie's own backup** (zip in the `data` volume, so inside the vzdump): take one before every upgrade.

## 6. Rollback

- Before step 3 nothing is changed: close the branch.
- Route: delete `routes-mealie.yml`, then `--limit rproxy --tags stacks`.
- Guest, on orisa as root: `pct stop 132 && pct destroy 132`. Remove the host_vars and inventory entry.
- Database: the `postgres_server` role only creates. To remove `mealie`, delete the entry from `db.yml`, then as the `postgres` user on `db` drop the `mealie` database and then the `mealie` role by hand (psql), and remove the `pg_hba` line.
- Image rollback after a migration: restore the Mealie backup or the vzdump, then revert the pin.

## 7. Not verified yet

- `sslrootcert=system` does not work: the OpenSSL bundled in `psycopg2-binary` ignores it ("certificate verify failed"), so the URL points at the image's CA file `/etc/ssl/certs/ca-certificates.crt` instead.
- Whether Mealie's backup feature writes a usable archive on PostgreSQL (upstream docs only).
- The vzdump job scope (section 5).
- Memory: 1280 MB and the 900M cap are estimates.
