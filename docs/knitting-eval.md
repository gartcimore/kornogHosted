# Knitting apps under evaluation: Knitting Library and Yarnl

**Status (2026-12-24): applied and verified.** The `knit` guest, both stacks, the `yarnl` database role, the Traefik routes, the probes and the UniFi DNS records are live. Both apps run side by side on one guest until one is chosen. LAN and VPN only: Traefik route with `lan-vpn`, no public DNS, no port forward.

| | Knitting Library | Yarnl |
|---|---|---|
| URL | `https://knitting-library.kornoglab.fr` | `https://yarnl.kornoglab.fr` |
| Version | 1.1.0 (MIT) | 0.11.6 (MIT) |
| Image | `zeetlex/knitting-library:1.1.0@sha256:2a1c4764...` | `titandrive/yarnl:0.11.6@sha256:884ed90b...` |
| Port on the guest | 8080 | 3000 |
| Data | SQLite in the `data` volume, logs in `logs` | PostgreSQL on `db` (role and database `yarnl`, TLS `verify-full`), patterns in the `users` volume |
| Stack on the guest | `/opt/knitting-library`, unit `knitting-library` | `/opt/yarnl`, unit `yarnl` |
| First admin | user `admin`, password in `knitting-library/admin-password` (git-secret) | user `admin`, `ADMIN_PASSWORD` in `yarnl/.env` (git-secret) |

Guest: `knit`, VMID 134, `192.168.0.34` (`.33` is pachimari), 1 core, 1536 MB, 256 MB swap, 10 GB, start order 3. Definition in `ansible/host_vars/knit.yml`.

## Notes

- Knitting Library: `TRUSTED_PROXIES` is the rproxy guest (`192.168.0.21`), `ALLOWED_ORIGINS` its own URL. Mail, OIDC and AI are off. The first admin is created only while the database is empty, so changing the password file later does not change the password. Reset with `docker exec -it knitting-library python -m app.cli reset-password admin`. The entrypoint reads the password file as root, so it is `root:root 0400`.
- Yarnl: its code sets no `ssl` option, so node-postgres takes `PGSSLMODE=verify-full` from the environment (Node's bundled CAs verify the Let's Encrypt wildcard). The admin password is only applied on first run.
- Neither image defines a healthcheck, so the compose files add a `wget` one.
- Metrics: node exporter of `.34` and blackbox probes of both URLs (`monitoring/prometheus/prometheus.yml`). Logs through Alloy. Backups: the nightly vzdump (guest), `pg-backup` (Yarnl database).

## Create and deploy

```bash
# [OWNER] orisa sudo (-K); creates only `knit`. Secrets must be revealed first (see the three make-secrets.sh headers).
cd ansible
ansible-playbook site.yml -K --limit orisa,knit
ansible-playbook site.yml --limit rproxy --tags stacks      # routes
ansible-playbook site.yml --limit monitoring --tags stacks  # probes
```

## Remove the loser

Common to both: delete the route file edits, the probe line, the DNS record, then deploy.

1. Remove the app's router and service from `rproxy/traefik/dynamic/routes-knitting.yml` (delete the file if both go), then `--limit rproxy --tags stacks`.
2. Remove its URL from the blackbox list in `monitoring/prometheus/prometheus.yml`, then `--limit monitoring --tags stacks`.
3. Delete its UniFi local DNS A record.
4. Remove its `compose_stacks` entry from `ansible/host_vars/knit.yml`, its directory, its renovate path and its `*.secret` file (`git secret remove <file>`, then `git rm`).
5. On the guest: `sudo systemctl disable --now <unit>`, `sudo rm /etc/systemd/system/<unit>.service`, `sudo systemctl daemon-reload`, `cd /opt/<unit> && sudo docker compose down -v`, `sudo rm -r /opt/<unit>`.

Extra for Yarnl: remove the `yarnl` entry from `postgres_server_services` in `ansible/host_vars/db.yml`, then on `db` as `postgres`: `DROP DATABASE yarnl; DROP ROLE yarnl;` and delete the `yarnl` line from `pg_hba.conf`, then reload. Remove `PG_PASSWORD_YARNL` from `postgres/db-passwords.env` and re-hide it.

When both are gone: `pct stop 134 && pct destroy 134` on orisa, and remove `knit` from the inventory, `host_vars/knit.yml`, the `.34` row and the `knit` node scrape.

## Verification

1. `docker ps` on `192.168.0.34`: both containers `healthy`. `docker logs yarnl` shows no SSL or connection error.
2. On `db`: `pg_stat_ssl` shows `ssl = t` for the `yarnl` session.
3. Both URLs return the login page over HTTPS from the LAN and 403 from another network.
4. Prometheus: `probe_success` is 1 for both URLs, node `knit` is up.
