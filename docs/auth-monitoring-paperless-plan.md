# Plan: Authelia (Traefik only), monitoring stack, Paperless

Status: **planned 2026-11-25.** Update 2026-12-18: **Part 3 (Paperless and the shared Valkey guest) is written as code on branch `feat/paperless`, not applied** (runbook in [paperless.md](paperless.md)). DNS records `paperless` and `valkey` and the Ymir folders `data/paperless/{media,consume,export}` exist. Final sizing differs from the Guest section below (2 cores, 2 GB RAM, start order 3, Valkey from the Debian package, DB TLS `verify-full`, Paperless 3.6.2). Earlier status: Updated 2026-12-18: **Part 2 (monitoring) is written as code and checked offline, not applied** (branch `feat/monitoring`, runbook in [monitoring.md](monitoring.md)). Paperless is built first and on its own (it needs neither Authelia nor monitoring), and its backup prerequisite now builds on the Ymir USB backup. This plan narrows [auth-and-hardening-plan.md](auth-and-hardening-plan.md) and picks three services from [potential-services.md](potential-services.md). Every command and setting below is a proposal to check, not something tested here.

## Decisions taken

| Decision | Choice | Source |
|---|---|---|
| Identity provider | Authelia, Pocket ID not used | conversation 2026-11-25 |
| What Authelia protects | Only Traefik's own surfaces. The *arr apps, Jellyfin, Seerr, Homarr, Grafana and Paperless keep their own logins and are not put behind forward-auth | conversation 2026-11-25 |
| Services to build | Authelia, Grafana + Prometheus + Loki, Paperless-ngx + Gotenberg | conversation 2026-11-25 |

Confirmed 2026-11-25: protection starts with the Traefik dashboard and the Prometheus UI (which has no login of its own). More services are expected to be added later, see "Adding services later". Putting the *arr apps behind Authelia would need the container-name changes listed in the hardening plan first.

## Overview

| Guest | VMID / IP | Runs | Start order | RAM ceiling | Disk |
|---|---|---|---|---|---|
| `auth` | 125 / `.25` | Authelia (Docker) | 2 | 512 MB | 4 GB |
| `monitoring` | 127 / `.27` | Prometheus, Loki, Grafana (Docker) | 4 | 3 GB | 40 GB |
| `paperless` | 128 / `.28` | Paperless-ngx (Docker) | 3 | 2 GB | 16 GB local, documents on Ymir |
| `valkey` | 129 / `.29` | shared Valkey (broker for Paperless, reusable by later services) | 2 | 512 MB | 4 GB |

Changes to existing guests: `db` (two new roles), `rproxy` (routes, one middleware, dashboard and metrics enabled), orisa host and the Docker guests (log and metrics agents).

`.27` and `.28` were proposed for Valkey and Infisical in the shelved [valkey-infisical-plan.md](valkey-infisical-plan.md). That plan is shelved, so the addresses are reused. Update [ip-inventory.md](ip-inventory.md) in the same commit that creates each guest.

RAM: the ceilings add up to 6.5 GB. orisa has 12.7 GB with about 9 GB available (`free -m`, 2026-12-18; it was about 8 GB available on 2026-11-25). They are limits, not reservations, and real use will be lower. Re-measure with `free -m` on orisa after each guest.

Start order: `db` and `rproxy` are 1, `jellyfin` 2, `arr` 3. `auth` and `paperless` need the database, so they start at 2 or later. `monitoring` starts last.

## Part 1: Authelia in front of Traefik

### Status and corrections (2026-12-19)
- **Phase 1 is done: the Traefik dashboard is at `https://traefik.kornoglab.fr` behind a LAN allow-list and basic auth** ([traefik-dashboard.md](traefik-dashboard.md)). Phase 2 (this Part) swaps the `traefik-auth` middleware for `authelia@file`.
- `prometheus.kornoglab.fr` now points directly to `192.168.0.27` (UniFi A record, port 9090), with no Traefik route and no login on the LAN. Putting it behind Authelia means a new route, a DNS change to `.21` and closing port 9090 to the LAN. Decide that when Authelia exists.
- The `metrics` entrypoint (`:8082`, bound to `192.168.0.21`) and `--metrics.prometheus` already exist, and so does `--api.dashboard=true`. Traefik changes 3 below is done.
- Gotenberg and Tika are not installed (Paperless runs as one container), so they need no protection.

### Scope
- Protected through forward-auth: `traefik.kornoglab.fr` (dashboard, currently basic auth) and, optionally, `prometheus.kornoglab.fr` (see the status above).
- Not routed or protected: Loki (stays internal, no route).
- Grafana and Paperless use their own logins. Optional later: OIDC through Authelia for both, not part of this plan.

Adding services later (decided 2026-11-25: the scope will probably grow). Protecting one more service takes two small edits and no change to Authelia's structure:
1. In the service's route file in `rproxy/traefik/dynamic/`, add `middlewares: [authelia@file]` to its router.
2. In Authelia's `access_control`, add a rule for its hostname (policy `one_factor` or `two_factor`).

Use it for web UIs that have no login of their own, or whose login you do not trust. Leave out services whose phone, TV or desktop apps cannot follow a login redirect (Jellyfin, Seerr's apps, Calibre-web OPDS clients). For apps with their own login, the better integration is OIDC, not forward-auth. That is the point where Authelia becomes a dependency of that app.

### Guest
- LXC `auth`, VMID 125, `192.168.0.25`, 1 core, 512 MB, 256 MB swap, 4 GB disk, start order 2. Definition in `ansible/host_vars/auth.yml`, host added to `guests` in `ansible/inventory/hosts.yml`. Docker plus `compose_stack`, like `rproxy`.
- Image tag pinned (not `:latest`). Compose stack in a new `auth/` folder, deployed to `/opt/auth`.

### Authelia configuration (to check against the current Authelia docs)
- Portal `https://auth.kornoglab.fr`, session cookie domain `kornoglab.fr`. WebAuthn needs that HTTPS name, which exists.
- Users: file backend (`users_database.yml`), one admin account, password hashed with Authelia's own CLI. No LDAP.
- Storage: PostgreSQL on `db` (role `authelia` and its client address `192.168.0.25` are already in `host_vars/db.yml`). Sessions in memory, which is fine for a single instance. A restart logs everyone out.
- Notifier: SMTP, through a small Postfix in the `auth` stack (decided 2026-11-25, the filesystem notifier is not enough). The relay on orisa (`postfix_relay`, applied 2026-11-21, direct delivery to the OVH redirection address) is a Postfix bound to loopback on the Proxmox host for Proxmox notifications. Guests cannot reach it, and opening it to the LAN would change the host's mail settings. Instead, copy its design in a compose service next to Authelia: a Postfix container with direct delivery (no relay host, IPv4 only, short queue lifetime), listening only on the compose network, and Authelia pointed at it without authentication or STARTTLS (`disable_starttls`, no credentials, inside one host). Same sender convention as the host relay (a dedicated envelope sender) so bounces do not loop.
  - To verify before relying on it: outbound port 25 from the guest to the internet (it works from orisa, so very likely the same), that mail from `kornoglab.fr` reaches the redirection address and is not rejected as spoofed (the host relay already proved this path, check SPF with the same sender), and what the redirection address forwards to.
  - This stack can later serve Grafana alert emails and Paperless mail by moving the Postfix into its own small guest (`mail`). Not now.
- Second factor: WebAuthn with the YubiKey as primary, TOTP as backup.
- Access control: default policy `deny`, rules `two_factor` for `traefik.kornoglab.fr` and `prometheus.kornoglab.fr`.
- Secrets (JWT secret, session secret, storage encryption key, database password, user hash) in `auth/.env` or secret files, encrypted with git-secret like `arr/.env`. The storage encryption key cannot be replaced afterwards without losing stored data, so keep an offline copy.

### Traefik changes (`rproxy`)
1. New file `rproxy/traefik/dynamic/auth.yml`: middleware `authelia` of type `forwardAuth`, address `http://192.168.0.25:9091/api/authz/forward-auth`, `trustForwardHeader: true`, and response headers `Remote-User`, `Remote-Groups`, `Remote-Email`, `Remote-Name`.
2. New route file `routes-auth.yml`: `auth.kornoglab.fr` to `http://192.168.0.25:9091` (no middleware), `traefik.kornoglab.fr` to `api@internal` with middleware `authelia@file`, `prometheus.kornoglab.fr` to `http://192.168.0.27:9090` with the same middleware.
3. `rproxy/docker-compose.yml`: `--api.dashboard=true` and `--metrics.prometheus=true` on a separate `metrics` entrypoint (`:8082`) are done. Do not enable `--api.insecure`.
4. Authelia must trust only `192.168.0.21` as proxy for the `X-Forwarded-*` headers, not the whole subnet.

### DNS (UniFi, by hand)
`auth`, `traefik`, `prometheus`, `grafana`, `paperless` `.kornoglab.fr` to `192.168.0.21`. The wildcard certificate already covers them.

### Failure behavior and recovery
- Fails closed: if `auth` is down, the dashboard and the Prometheus UI are unreachable. Nothing else depends on it, so the services you use every day keep working. That is a direct benefit of the narrow scope.
- Fallback access: Prometheus and Grafana are still reachable at their guest addresses on the LAN, and the Traefik dashboard can be re-enabled on a local port by editing the compose file.

### Checks
1. `https://auth.kornoglab.fr` shows the portal with a valid certificate. Register the YubiKey and a TOTP.
2. `https://traefik.kornoglab.fr` redirects to the portal when logged out, shows the dashboard after two-factor.
3. Stop the `auth` container: both protected URLs fail, the *arr UIs, Jellyfin and Homarr still load.
4. In `db`: `journalctl -u postgresql` shows a TLS connection from `.25`, and `psql` from another address is rejected.
5. Restart the guest: Authelia comes back after `db` (start order).

## Part 2: Monitoring (Grafana, Prometheus, Loki)

### Where it runs
Status 2026-12-18: built as code, see [monitoring.md](monitoring.md). Differences from this text: node metrics come from `prometheus-node-exporter` (apt) on orisa and every guest, Alloy runs only as the Docker log agent, the alert rule for a failed backup job is left out (no metric for it), and `zigbee` and `auth`/`paperless` are scraped once they exist.

Prometheus, Loki and Grafana go in the same guest, one Compose stack: they are deployed, upgraded and backed up together, and splitting them would add three guests and network hops for no gain at this scale.

The real question is whether that guest belongs on orisa, because monitoring on orisa cannot report that orisa is down.

| | On orisa (proposed) | On Ymir (Container Manager) |
|---|---|---|
| Fits the repo | Yes: Ansible, LXC definition, vzdump backup, same pattern as other guests | No: DSM is not managed by Ansible, backups would be separate |
| Resources | Uses about 1.5 GB of the 8 GB free | Ymir has 14 GB free RAM and a low load. The J4125 is slow, but ten or so targets are a light load. Disks are spinning, acceptable at this write volume |
| Orisa goes down | Monitoring goes down with it | Still running and can report it |
| Ymir goes down | Monitoring keeps running, but loses the NAS metrics | Monitoring is down, same as everything that depends on Ymir |

Decision: orisa, like the other guests, for consistency and backups. Cover the gap with one independent check that does not depend on orisa: for example a dead-man ping (a free external service, or a container on Ymir) that alerts to Discord when orisa's monitoring stops reporting. `disk_alert` and `boot_alert` already run on the host. This extra check is a later, small item.

### One name per service (owner question, 2026-12-18)
Other services and agents connect to Prometheus and Loki directly, not through Traefik. So each service gets its own DNS name from the start, all pointing at the `monitoring` guest for now: `prometheus.kornoglab.fr` (port 9090), `loki.kornoglab.fr` (port 3100), `grafana.kornoglab.fr` (through Traefik). Every agent and datasource uses these names, never the IP. If one service later moves to its own guest, only its DNS record changes. Shared infrastructure that unrelated stacks depend on (`db`, `valkey`) has its own guest; the three monitoring services form one product and stay together.

### Guest
- LXC `monitoring`, VMID 127, `192.168.0.27`, 2 cores, 3 GB RAM, 512 MB swap, 40 GB disk on local NVMe, start order 4. Docker plus `compose_stack`, stack in a new `monitoring/` folder.
- Prometheus and Loki data stay on local disk. Never on NFS: Prometheus's database does not behave well there.
- Retention to start with: Prometheus 15 days, Loki 14 days. Check actual disk use after a week, then adjust. vzdump backs up the guest, so the disk size also affects backup time. Dashboards and datasources are provisioned from files in the repo, so Grafana's own database can be lost without losing the setup.

### What to collect

| Source | Method | Notes |
|---|---|---|
| orisa host | Grafana Alloy (apt) or `prometheus-node-exporter`, plus `prometheus-pve-exporter` in the monitoring guest | Proxmox needs an API user and token with the `PVEAuditor` role, created by hand. Keep it read-only |
| Docker guests (`rproxy`, `jellyfin`, `arr`, `auth`, `paperless`) | One Alloy container per guest: node metrics and container logs, pushed to Loki and Prometheus (remote write) or scraped | See the decision below on Docker access |
| `db` (native) | Alloy or node-exporter from apt, journal logs. `postgres_exporter` later | |
| Traefik | `--metrics.prometheus` on `:8082` | Request rates and error codes per route |
| ymir | node-exporter container in Container Manager, or SNMP | Disk, volume and temperature. Check which is easier on DSM |
| UPS (`.138`) | NUT exporter against the UniFi UPS | Later, after `nut_client` is applied |

Start small: host and guest metrics, Traefik metrics and logs from all guests. Add the rest after the first week.

### Decision: how log agents read Docker logs
What it is about: Docker writes every container's output to files on the guest. A small agent (Alloy) must read them and send them to Loki. The agent can learn which container a line came from in one of two ways.
- Option A: give the agent access to Docker's control socket, so it can ask Docker for container names. Correction to an earlier version of this plan: mounting the socket with `:ro` does **not** make it read-only. The flag only stops the file from being deleted. Anything that can talk to the socket can still start, stop or create containers, which is root-level control of the guest. Traefik was deliberately kept off the socket for that reason.
- Option B: the agent only reads the log files, no socket. A line then carries a container ID such as `3f2a9c...` instead of `radarr`. Fix: set the Docker logging option `tag` to the container name once in each guest's `/etc/docker/daemon.json` (managed by the `docker_host` role) so the name is written into the log files. To verify that it reaches Alloy as a usable label before building everything on it.
- Option C: the agent talks to Docker through a filter that only allows read calls (a socket proxy). Names without full control, one more container to run.
- Recommendation: **B.** You do not need to decide anything beyond saying yes. If the names turn out hard to use, C is the next step.

### Alerts
- Grafana alerting to the existing Discord webhook. First rules: guest or host down, disk above 85 %, memory above 90 %, Traefik 5xx rate, certificate expiry (the hardening plan notes nobody watches the wildcard certificate today), backup job failed.
- `disk_alert` and `boot_alert` Ansible roles already exist on the host. Do not duplicate them. Keep them as the independent alert path: monitoring cannot report its own outage.

### Access
- `grafana.kornoglab.fr` to `192.168.0.27:3000`, Grafana's own login (admin account, password in git-secret). Anonymous access off.
- `prometheus.kornoglab.fr` behind Authelia (Part 1). Loki has no route and listens only on the guest's LAN address.
- Loki and Prometheus themselves have no authentication. Until the guest firewall exists (hardening plan), anything on the LAN can push or query. Accept for now, note it.

### Checks
1. Grafana shows the Prometheus and Loki datasources as healthy.
2. A dashboard displays orisa, each guest and Traefik.
3. Logs from every Docker guest appear in Loki, searchable per container.
4. Stop a guest: the alert reaches Discord.
5. After 7 days, record the disk use of `monitoring` and the RAM of the host here.

## Part 3: Paperless-ngx with Gotenberg

### Prerequisite: back up the documents (updated 2026-12-18)

Ymir now has a backup: Hyper Backup task `ymir-usb` to an external USB drive, run by hand about once a month and kept away from the rack (see [ymir-backup.md](ymir-backup.md), first run 2026-12-18). That replaces the earlier Ymir-to-drogo decision of 2026-11-25. For Paperless this means:

- **Add `data/paperless` to the `ymir-usb` source list** before the first real document is imported. The task ticks `data` subfolders one by one, so a new folder is not picked up on its own.
- **A monthly USB run is too far apart for documents.** A paper you scan and then shred exists only in Paperless until the next run. Add a small daily Hyper Backup task on Ymir for `data/paperless` only (media plus the `document_exporter` output) to drogo, the mirror image of the drogo-to-Ymir `homes` task created 2026-12-18. drogo is in the same rack, so this covers a dead NAS or a deleted file, not a fire. The USB drive stays the off-site copy.
- Optional off-site copy: drogo already sends its shares to Amazon S3 weekly (task `S3 1`). If the daily copy lands in a drogo share that `S3 1` covers, the documents get an off-site cloud copy too.

### Guest
- LXC `paperless`, VMID 128, `192.168.0.28`, 2 cores, 2 GB RAM, 512 MB swap, 16 GB local disk, start order 3 (decided 2026-12-18, replaces 4 cores, 3 GB, order 2). Docker plus `compose_stack`, stack in a new `paperless/` folder.
- OCR is CPU-heavy at import and idle otherwise, so cores are shared in practice. 4 cores are a ceiling for bursts.

### Decisions (owner, 2026-12-18)

- **No Gotenberg and no Tika at first.** Paperless handles PDFs and images (scans, phone photos). Office files and emails are not imported. Add both containers later if needed (about 1 GB RAM more).
- **Two ways in:** upload through the web page, and the consume folder on Ymir, reachable over SMB from a scanner or a phone app (share path to settle at build time, see Storage).
- **Email import: off** (no mail account wired for it).
- **Broker: a shared Valkey guest**, not a Redis container inside the stack, so later services can reuse it. This revives the Valkey half of the shelved [valkey-infisical-plan.md](valkey-infisical-plan.md); Infisical stays shelved. Address `.29` / VMID 129 (`.27` is now planned for monitoring). Cost of the choice: one more guest to keep up, and Paperless's task queue stops when that guest is down. Paperless does not lose documents then, uploads wait until Valkey is back.

### Containers
- `paperless-ngx` (pinned tag), the only container in the stack.
- Broker: `PAPERLESS_REDIS=redis://paperless:<password>@valkey.kornoglab.fr:6379` (or `rediss://` with TLS, see the Valkey guest). One ACL user `paperless` limited to its own key prefix.

### Valkey guest (`valkey`, `.29`, VMID 129)
- LXC, 1 core, 512 MB RAM, 4 GB disk, start order 2 (before `paperless`, which is 3).
- Valkey from the Debian 13 package if it exists there, else the official container (to check at build time).
- Security as in the shelved plan: bind to the LAN address, protected mode, one ACL user per service with its own password (git-secret), default user disabled. TLS with the wildcard certificate is optional on a LAN-only broker; start without it to keep it simple, and use `rediss://` later if the hardening plan wants it.
- Persistence: AOF on, `maxmemory` about 256 MB with `noeviction` (a broker must not drop queued tasks).
- Backup: nightly vzdump like every guest. Contents are a task queue, losing them costs at most the tasks in flight.
- DNS: `valkey.kornoglab.fr` to `192.168.0.29` directly (not through Traefik, it is not HTTP).

### Storage

| Data | Location | Reason |
|---|---|---|
| Documents (`media`) | Ymir, `/mnt/dataYmir/paperless/media`, bind mount | Bulk data stays on Ymir. 5.5 TB free |
| Consume folder | Ymir, `/mnt/dataYmir/paperless/consume`, bind mount | A scanner or a phone app can drop files here over SMB or NFS |
| Export folder | Ymir, `/mnt/dataYmir/paperless/export` | Target of the `document_exporter` backup |
| Search index and classifier (`data`) | Guest local disk | Small, read often. Poor fit for NFS |
| Database | `db` guest, role `paperless` | PostgreSQL 17, TLS, nightly dumps. Client address `192.168.0.28` |

- Ownership: documents on Ymir need a stable owner. Reuse the idmap approach of the `arr` guest (guest UID/GID 1000 is host 1000) and run Paperless with `USERMAP_UID=1000` and `USERMAP_GID=1000`. The paths to create on Ymir, and the permission fix for DSM POSIX bits noted in the README, are to check at build time.
- Backups: vzdump skips bind mounts, so the guest backup does not contain the documents. A scheduled `document_exporter` run into `export/` writes a second copy, but on the same Ymir. **Ymir has no backup today (confirmed 2026-11-25), and documents are the one kind of data here that cannot be downloaded again.** A backup of the Paperless share is therefore a prerequisite for putting real documents in Paperless, see "Prerequisite: back up Ymir" below.

### Database role (db guest)
- Add `paperless` to `postgres_server_services` in `ansible/host_vars/db.yml` with `clients: ["192.168.0.28"]`. Generate its password the way the existing roles do (`postgres/make-secrets.sh`, `db-passwords.env.secret`), then apply with `--tags postgres`.
- Check the connection limit (`max_connections` is 50) against Authelia and Paperless pools.
- Paperless's database connection with TLS (`PAPERLESS_DBSSLMODE`) to verify against the current docs, the `db` guest only allows TLS.

### Configuration
- `PAPERLESS_URL=https://paperless.kornoglab.fr`, route `paperless.kornoglab.fr` to `192.168.0.28:8000`. Own login, no forward-auth.
- OCR languages: French and English (`PAPERLESS_OCR_LANGUAGE`, extra languages installed through `PAPERLESS_OCR_LANGUAGES`).
- `PAPERLESS_TIME_ZONE=Europe/Paris`.
- Secrets (`PAPERLESS_SECRET_KEY`, admin password, database password) in `paperless/.env`, encrypted with git-secret.
- Email import and notifications need an SMTP server. The relay on orisa is for the Proxmox host only (loopback, see the Authelia section). Mail features are left out until a shared mail path exists (see the end of the Authelia notifier note).

### Checks
1. `https://paperless.kornoglab.fr` loads with a valid certificate, admin can log in.
2. Drop a scanned PDF in `consume/`: it is OCRed, indexed and searchable.
3. Upload a `.docx` and an `.eml`: they convert through Gotenberg and Tika (skip if those two are left out).
4. Files in `media/` on Ymir show the expected owner on both sides.
5. Run `document_exporter`, check the export folder.
6. Restore test: restore the guest from vzdump and the database from the nightly dump, confirm documents still open. Same restore discipline as the `rproxy` and `db` guests.

## Order of work

1. **Authelia** (Part 1, `db` already has its role). Without it nothing else is blocked, but it exercises the guest-creation path again.
2. **Monitoring** (Part 2). Then re-measure RAM before adding anything else, as it shows what the guests really use.
3. **Ymir backup** (Part 3, prerequisite). Choose a target and set it up before importing real documents.
4. **Paperless** (Part 3).

Each guest follows the existing pattern:
1. `ansible/host_vars/<name>.yml` and the host in `inventory/hosts.yml`.
2. Row in `ip-inventory.md` and UniFi DNS records (by you).
3. Secrets generated and encrypted with git-secret (by you).
4. `ansible-playbook site.yml --limit <name>` creates the guest, then `--tags docker,stacks` deploys it. Always `--check` first.
5. `rproxy` route files, applied with `--limit rproxy --tags stacks`.
6. Backup job already covers all guests (02:00, `ymir-backup`). Confirm the new guest appears and do one restore test.

## Open points

- Docker log access for the agents: recommendation is B (files plus a container-name tag), needs your yes.
- Ymir backup to drogo: drogo's free space, the folders in scope, the schedule, and the later move to another location (VPN and target type).
- Schedule a monthly data scrub on Ymir (never run so far).
- Do you want Tika and Gotenberg from the start, or only PDF and image scans?
- Metrics for Ymir: node-exporter container or SNMP.
- Whether Grafana and Paperless should later use Authelia as an OIDC provider, which would make Authelia a dependency for them.

## Needs the user

UniFi DNS records, generating and encrypting secrets, the Proxmox API token for the exporter, creating the folders on Ymir, the apply commands, the first logins (Authelia WebAuthn registration, Grafana admin, Paperless admin).
