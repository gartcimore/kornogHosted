# Matrix chat server: runbook (Tuwunel + Element Web, LAN only)

**Status (2026-12-20): applied from branch `feat/matrix` (not merged). Guest 131 runs, the stack answers on the LAN through Traefik, the backup ran once. Accounts `@gart` and `@chas` exist and are both server admins; registration is closed. Phone and VPN tests are open.** The sections below were the plan; the files they describe now exist in the repo and the sketches are the real files. Config keys were checked against `tuwunel-example.toml` at tag v2.1.1. Steps marked [OWNER] are done by you (the `-K` play on orisa needs orisa's sudo password).

Goal: a private chat server for the owner and family. Reached on the LAN, and later through a VPN into the LAN. No federation, nothing exposed to the internet, no port 8448, no public DNS.

## 0. Versions and upstream facts

Read on 2026-12-20. Re-check before applying.

| Part | Pin | Source |
|---|---|---|
| Tuwunel (homeserver) | `ghcr.io/matrix-construct/tuwunel:v2.1.1` (released 2026-12-15, tag exists on ghcr.io) | [releases](https://github.com/matrix-construct/tuwunel/releases), [Docker page](https://matrix-construct.github.io/tuwunel/deploying/docker.html) |
| Element Web | `ghcr.io/element-hq/element-web:v1.12.38` (released 2026-12-17, tag exists; same image as `vectorim/element-web` on Docker Hub). 1.12.38 is a security release (fixes in matrix-sdk-crypto), do not pin older | [release](https://github.com/element-hq/element-web/releases/tag/v1.12.38), [install.md](https://github.com/element-hq/element-web/blob/develop/docs/install.md) |

Facts taken from [`tuwunel-example.toml`](https://github.com/matrix-construct/tuwunel/blob/main/tuwunel-example.toml) (main branch, the file that documents every key), the Docker page and the [backup page](https://matrix-construct.github.io/tuwunel/backups.html):

- **Database:** embedded RocksDB under `database_path` (default `/var/lib/tuwunel`), no separate database server. Uploaded media is stored under the same path by default.
- **`server_name` is fixed:** "the first start records `server_name` in the database, and a database recorded under another name is refused, so changing the name later means starting over with an empty database."
- **Config:** no file is read unless named by `TUWUNEL_CONFIG` or `-c`. Environment variables override the file: `TUWUNEL_` + key path with `__` between levels (`database.backup.path` becomes `TUWUNEL_DATABASE__BACKUP__PATH`). **Misspelled keys are ignored**, so set `configuration.error_on_unknown_opts = true` (done below).
- **Federation:** on by default. `[global.federation] enable = false` makes a closed server: "Local users and rooms keep working; the federation and key endpoints answer 403". Upstream warns that switching it off after installation risks breakage, so it is off from the first start.
- **Registration:** off by default. `[global.registration] enable = true` with `token` or `token_file` allows sign-up only with that token. "On a new server the first account to register becomes an admin" (`grant_admin_to_first_user`, default on).
- **Online backup:** `[global.database.backup] path` and `keep`; `!admin server backup-database` runs it; `admin.signal_execute` plus `SIGUSR2` runs an admin command from a timer. Restore is `--restore-backup` on the command line only. Backups hold the database only, **not media**.
- **Client discovery:** `/.well-known/matrix/client` is served by Tuwunel only when `[global.well_known] client` is set.
- **Sliding sync:** the example config documents native sliding sync handling (`timeout_max`, room heroes), which Element X needs. No separate proxy.
- **Metrics:** no Prometheus endpoint is documented in the example config (only OpenTelemetry trace export and Sentry). Plan: no Tuwunel metrics, use the probes in section 7.
- **Health:** the image ships a `HEALTHCHECK` (`tuwunel --health-check`, calls `/_tuwunel/server_version`) and the first start after an upgrade can run a long database migration, so the container needs `stop_grace_period: 30m` (upstream compose does the same).
- **Memory:** upstream gives no figure in the pages read. Assumption: a few hundred MB for a family server. Measure in Grafana after a week and adjust (sizing, section 2).

## 1. server_name and hostnames

Decision (owner): **`chat.kornoglab.fr`**. User IDs are `@gart:chat.kornoglab.fr`.

- **Client API host = server_name = `chat.kornoglab.fr`.** Clients that start from a user ID look up `https://chat.kornoglab.fr/.well-known/matrix/client`, which is the same host, so no apex record, no extra route and no delegation. Tuwunel still serves that file (`[global.well_known] client`) because Element X reads it.
- **Element Web at `element.kornoglab.fr`**, its own router and container. The alternative (Element on `chat.kornoglab.fr` with path rules sending `/_matrix` and `/.well-known` to Tuwunel and everything else to Element) saves one DNS record but adds a rule that can shadow API paths. Two names are simpler. Element on another origin than the homeserver is normal (`disable_custom_urls` pins the server).
- Federation is off for good, so the name is never seen by other servers. It still cannot change later without an empty database.

## 2. Guest

New LXC guest `matrix` on orisa.

| Setting | Value | Why |
|---|---|---|
| IP / VMID | `192.168.0.31` / `131` | Convention VMID = 1 + last octet. `.30` is Home Assistant, `.21` to `.29` are guests (`.24` zigbee and `.25` auth are reserved), `.31` is not in [ip-inventory.md](ip-inventory.md). Checked in UniFi on 2026-12-20 (read only): `.31` is in no client record (the 48 clients UniFi lists, all shown online; no offline record returned), has no fixed-IP reservation, and lies outside the DHCP pool `.200` to `.240`. Ping got no answer. Note: `.27`, `.28` and `.29` already appear as wired clients (first seen 2026-12-18) although the inventory says "planned, not created"; unrelated to `.31` |
| Cores / RAM / swap | 1 / 1024 MB / 256 MB | Two users (plus possibly one bot) and little media. Tuwunel, an nginx container, Docker and Alloy fit in 1 GB; going lower saves little and risks OOM during a database migration. Measure in Grafana, raise if needed |
| Disk | 8 GB | RocksDB, little media and the local backup copy (7 online backups of a small database). Local disk on purpose: RocksDB must not run on NFS |
| `startup_order` | 3 | After `rproxy`, `db`. Nothing else is needed |
| Mounts | `mp0: /mnt/dataYmir/matrix,mp=/mnt/ymir-matrix` | Backups only, same pattern as `db` (`postgres_backup`). A bind mount, so vzdump skips it |
| Docker | yes (`docker_host`, `compose_stack`), Alloy stack for logs | As on `paperless` |

A bot, if wanted later, is a normal user account with an access token (section 8); no appservice and no extra container.

Element Web runs as a second container of the same stack (the image is nginx plus static files and one `config.json`). Serving the files from Traefik instead would need a file server anyway, so a container is the smaller change.

### `ansible/host_vars/matrix.yml` (the repo file is the reference; this is the shape)

```yaml
---
# Matrix: Tuwunel + Element Web, LAN only. Runbook: docs/matrix.md
lxc:
  vmid: 131
  ip: 192.168.0.31
  cores: 1
  memory: 1024
  swap: 256
  disk_gb: 8
  startup_order: 3
  pct_options:
    # Backups only. Must exist on Ymir before the guest is created:
    # /volume1/data/matrix (owner and mode like postgres_backup).
    mp0: /mnt/dataYmir/matrix,mp=/mnt/ymir-matrix

ansible_host: "{{ lxc.ip }}"
docker_host_log_tag: true

compose_stacks:
  - name: matrix
    systemd_unit: matrix
    files:
      - { src: "{{ playbook_dir }}/../matrix/docker-compose.yml", dest: docker-compose.yml }
      - { src: "{{ playbook_dir }}/../matrix/tuwunel.toml", dest: tuwunel.toml }
      - { src: "{{ playbook_dir }}/../matrix/element-config.json", dest: element-config.json }
      - { src: "{{ playbook_dir }}/../matrix/.env", dest: .env, mode: "0600" }
  - name: alloy
    systemd_unit: alloy
    files:
      - { src: "{{ playbook_dir }}/../alloy/docker-compose.yml", dest: docker-compose.yml }
      - { src: "{{ playbook_dir }}/../alloy/config.alloy", dest: config.alloy }
```

Also: add `matrix:` under `guests` in `ansible/inventory/hosts.yml` (the guests group). Not under `native_guests`.

### `matrix/docker-compose.yml` (as in the repo)

```yaml
services:
  tuwunel:
    image: ghcr.io/matrix-construct/tuwunel:v2.1.1
    container_name: tuwunel
    restart: unless-stopped
    stop_grace_period: 30m          # a migration must not be killed (upstream)
    ports: ["8008:8008"]
    env_file: .env                  # TUWUNEL_REGISTRATION__TOKEN
    environment:
      TUWUNEL_CONFIG: /etc/tuwunel.toml
    volumes:
      - ./tuwunel.toml:/etc/tuwunel.toml:ro
      - db:/var/lib/tuwunel          # database and media
      - backup:/var/backups/tuwunel  # local backup repository
  element:
    image: ghcr.io/element-hq/element-web:v1.12.38
    container_name: element
    restart: unless-stopped
    ports: ["8009:80"]
    volumes:
      - ./element-config.json:/app/config.json:ro
volumes:
  db:
  backup:
```

### `matrix/tuwunel.toml` (sketch, no secret in it)

```toml
[global]
server_name = "chat.kornoglab.fr"     # CANNOT be changed later
database_path = "/var/lib/tuwunel"

[global.configuration]
error_on_unknown_opts = true            # misspelled keys are otherwise ignored

[global.http.listen]
address = ["0.0.0.0"]                   # Docker needs this
port = [8008]

[global.federation]
enable = false

[global.registration]
enable = true                           # sign-up needs the token in .env

[global.well_known]
client = "https://chat.kornoglab.fr"  # lets Element X find the server

[global.database.backup]
path = "/var/backups/tuwunel"
keep = 7

[global.admin]
signal_execute = ["server backup-database"]   # SIGUSR2 from the backup timer
```

Key names and nesting follow the v2 example file. Check them against `tuwunel-example.toml` at the pinned tag at apply time; `error_on_unknown_opts` turns a typo into a start failure instead of a silent default. Open question 3 covers the one I could not confirm (`registration.token` through the environment; the fallback is `token_file`, see section 4).

### `matrix/element-config.json`

```json
{
  "default_server_config": {
    "m.homeserver": { "base_url": "https://chat.kornoglab.fr", "server_name": "chat.kornoglab.fr" }
  },
  "disable_guests": true,
  "disable_custom_urls": true,
  "brand": "kornoglab chat"
}
```

`disable_custom_urls` stops the web app from being pointed at another server. Other keys: [config.md](https://github.com/element-hq/element-web/blob/develop/docs/config.md).

## 3. Traefik routes and DNS

New file `rproxy/traefik/dynamic/routes-matrix.yml`, deployed with `ansible-playbook site.yml --limit rproxy --tags stacks`:

```yaml
# Matrix on the matrix guest (CT 131). LAN only: both routers use lan-vpn
# (defined below: LAN plus the WireGuard subnet). The file provider does not expand variables.
http:
  routers:
    matrix:
      rule: Host(`chat.kornoglab.fr`)
      entryPoints: [websecure]
      tls: {}
      middlewares: [lan-vpn]
      service: matrix
    element:
      rule: Host(`element.kornoglab.fr`)
      entryPoints: [websecure]
      tls: {}
      middlewares: [lan-vpn]
      service: element
  middlewares:
    lan-vpn:
      ipAllowList:
        sourceRange:
          - 192.168.0.0/24
          - 192.168.3.0/24   # WireGuard "wg  Asphodel" (UniFi). the VPN the owner uses (confirmed 2026-12-20); "One-Click VPN" 192.168.7.0/24 is not allowed
  services:
    matrix:
      loadBalancer:
        servers:
          - url: http://192.168.0.31:8008
    element:
      loadBalancer:
        servers:
          - url: http://192.168.0.31:8009
```

- One router per name carries everything (client API, `/.well-known/matrix/client`, `/_tuwunel/`). With the subdomain server_name no apex route and no `/.well-known` split are needed.
- No port 8448 and no federation route. The Traefik `websecure` entry point (443) is the only one used. Media uploads are capped by Tuwunel (`max_request_size`, 24 MiB default); Traefik has no body limit by default.
- **VPN (read in UniFi on 2026-12-20, read only).** Two WireGuard servers exist: `wg  Asphodel` (`192.168.3.0/24`, port 51820, no VLAN) and `One-Click VPN` (`192.168.7.0/24`, port 51822). Both sit in the firewall zone `Vpn`, and the only Vpn <-> Internal policies are the built-in "Allow All Traffic" in both directions, so `192.168.3.0/24` and `192.168.7.0/24` can reach `192.168.0.21:443` today. No custom policy blocks it. Nothing says the VPN source is masqueraded, so Traefik is expected to see `192.168.3.x`, which `lan-only` (`192.168.0.0/24`) rejects with 403. Confirm with the first test from outside (step 13).
- **`lan-only` or a new middleware: use a new one, `lan-vpn`** (above). `lan-only` is used today only by the Traefik dashboard (`routes-traefik.yml`). Widening it would also open that dashboard to VPN clients (basic auth still applies). If you want that, instead change `routes-traefik.yml`:
  ```diff
       lan-only:
         ipAllowList:
           sourceRange:
             - 192.168.0.0/24
  +          - 192.168.3.0/24
  ```
  and use `lan-only@file` in `routes-matrix.yml`. Recommendation: `lan-vpn`, so the dashboard stays LAN-only.
- [OWNER] UniFi Local DNS, two A records: `chat.kornoglab.fr` and `element.kornoglab.fr`, both to `192.168.0.21` ([homelab.md](homelab.md#local-dns-for-kornoglabfr-unifi)). VPN DNS: neither WireGuard server hands out DNS in its UniFi settings (`dhcpd_dns_enabled: false`, no `dhcpd_dns_1`). The DNS line of a WireGuard client comes from its own config file, which was not read. Each VPN client config must set `DNS = 192.168.0.1` (the gateway holds the Local DNS records). Otherwise the names do not resolve.
- The `*.kornoglab.fr` wildcard certificate already covers both names.

## 4. Accounts and secrets

- Registration is **closed except with a token**. The token is the only secret: `matrix/.env` holds `TUWUNEL_REGISTRATION__TOKEN=<random>` (mode 600, git-secret, same as `paperless/.env`).
- New `matrix/make-secrets.sh`, copied from the pattern of `paperless/make-secrets.sh` (`random`, `ensure`, never prints a value, keeps existing keys): creates the token with 32 alphanumeric characters. Then `git secret add matrix/.env && git secret hide`.
- Fallback if the environment key is not read by v2.1.1: write the token to `matrix/registration-token` and set `token_file = "/etc/tuwunel/reg_token"` plus a read-only mount (upstream's own example uses `token_file`).
- **First user is the admin** (`grant_admin_to_first_user`). So: [OWNER] register `owner` first, with the token, from Element Web. Then register the family accounts the same way and give each person the token in person.
- After the last family member has an account, set `registration.enable = false` in `tuwunel.toml` and redeploy. Re-open it only when someone new joins. Registered users keep working.
- More admins: `!admin users make-user-admin <username>` in the admin room (`#admins:chat.kornoglab.fr`). Lost admin access: start once with `--execute "users make-user-admin <username>"` ([troubleshooting](https://tuwunel.chat/troubleshooting.html#lost-access-to-admin-room)).

**Every user must save their Element security key.** Messages in private rooms are end-to-end encrypted: only the devices of the participants can read them. If a user loses their only device or logs out everywhere without the key, **their old messages cannot be read again, and nobody (not the admin, not a backup) can fix that**. At first login Element asks to set up "secure backup": choose "Generate a security key", save it in a password manager (not in the chat). The server backup in section 6 does not replace it.

## 5. Clients

| Client | Setup | Notes |
|---|---|---|
| Element Web | `https://element.kornoglab.fr`, server already set by `default_server_config` | Works on the LAN and over the VPN |
| Element (Android / iOS) | On the sign-in screen choose "Edit" / change server, enter `https://chat.kornoglab.fr` | Classic app, works with any homeserver |
| Element X (Android / iOS) | Account provider: `chat.kornoglab.fr` | Needs: native sliding sync (Tuwunel has it), a valid HTTPS certificate (the Let's Encrypt wildcard is), the name resolvable from the phone (LAN DNS or VPN with the UniFi DNS) and `/.well-known/matrix/client` (set in `tuwunel.toml`). **Not verified:** whether Element X accepts password login on this server or insists on an OIDC login page. Tuwunel has a built-in OIDC server (it starts only when `well_known.client` is set), so the first test with a phone is part of step 9 |
| Voice and video calls | Out of scope | Native LiveKit exists in Tuwunel 2.1 but needs a separate SFU. Not planned |

Push notifications on phones normally go through the Element push gateway on the internet (Element's servers receive a "something happened" ping, not the content). With no internet exposure of this server that still works outbound from the phone side. Accepted by the owner: Element's push gateway (outbound only, sends no message content).

## 6. Backups

What must be saved: the database (`db` volume) **and media** (same volume, `media/` folder). The online backup holds the database only, so media is copied by its own step.

Pieces, modelled on `postgres-backup.timer` of the `db` guest:

1. **Nightly job on the guest**, systemd timer at 03:45 Paris (after vzdump at 02:00, after the PostgreSQL dump at 03:30), script `matrix-backup`:
   1. `docker kill --signal=USR2 tuwunel` runs `server backup-database` (the `signal_execute` entry) into the `backup` volume, keeping 7. The result is logged in `docker logs tuwunel`; the script waits for a new entry in the repository and fails if none appears within 10 minutes.
   2. `rsync -a --no-owner --no-group --no-perms --delete` of the backup repository to `/mnt/ymir-matrix/db/`.
   3. `rsync` of the media folder (`/var/lib/docker/volumes/matrix_db/_data/media/`) to `/mnt/ymir-matrix/media/`. Media files never change once written, so a plain copy is consistent.
   4. On failure the job alerts Discord the same way as `postgres-backup` (read `ansible/roles/postgres_server/tasks/backup.yml` and reuse its failure hook). The repo has no node_exporter textfile collector, so there is no "last backup" metric.
2. Delivered by a small Ansible role `matrix_backup` (script, `.service`, `.timer`, `OnFailure`), tag `matrixbackup`, copied from the structure of the `postgres_server` backup task. Only the `matrix` host uses it.
3. **vzdump** (02:00 nightly, all guests, already set) saves the guest disk with the live database as a crash-consistent copy. It is the second line, not the first: a RocksDB copied while running is usually recoverable but not guaranteed. The bind mount `/mnt/ymir-matrix` is skipped by vzdump.
4. [OWNER, done 2026-12-20] On Ymir: create `/volume1/data/matrix` before the guest is created. In DSM Hyper Backup, tick `data/matrix` in `ymir-usb` and optionally add it to the daily copy to drogo, as for `data/paperless` ([ymir-backup.md](ymir-backup.md)). A new folder is not picked up by itself.

### Restore

1. **Database only damaged, guest fine:** `systemctl stop matrix`; copy `/mnt/ymir-matrix/db/` back into the `backup` volume; run a one-time container with the normal volumes:
   ```bash
   docker compose run --rm tuwunel --restore-backup \
     --maintenance --execute "users clear-one-time-keys" --execute "server shutdown"
   systemctl start matrix
   ```
   Add `--restore-backup=<id>` for an older backup (`!admin server list-backups` lists ids). `--restore-backup` only works as a command-line argument, by upstream design. Keep a copy of the current `db` volume first: restore replaces the RocksDB files.
2. **Guest lost:** `ansible-playbook site.yml -K --limit orisa,matrix` rebuilds it (empty), then restore as in 1. and copy `/mnt/ymir-matrix/media/` into the `media/` folder of the `db` volume. Or restore the vzdump archive from `ymir-backup` in the Proxmox UI.
3. **Why `clear-one-time-keys`:** a restored database gives back encryption keys that devices have already used up. Without clearing them, a few messages sent right after the restore may be undecryptable ([backup page](https://matrix-construct.github.io/tuwunel/backups.html), "One-time keys after a restore").
4. Do one restore test on a scratch CT (as for `rproxy`) before relying on this.

## 7. Monitoring

- **node_exporter:** automatic. `matrix` is in the `guests` group, so the `node_exporter` role installs it on the next run (`--tags nodeexporter`). Add `{ targets: ["192.168.0.31:9100"], labels: { host: matrix } }` to job `node` in `monitoring/prometheus/prometheus.yml`. The existing "guest not running" and "Target down" alerts then cover it.
- **Blackbox:** add `https://chat.kornoglab.fr` and `https://element.kornoglab.fr` to the `blackbox` targets (the comment there says a new route needs a line). `https://chat.kornoglab.fr` answers 200 on `/` only if Tuwunel's landing page does; if it does not, use a second job probing `https://chat.kornoglab.fr/_matrix/client/versions` (always 200, no login). Both feed the existing "Web name does not answer" alert and the certificate-expiry alert.
- **Tuwunel metrics:** none to scrape (section 0). The container healthcheck (`docker ps`) plus the blackbox probe is the coverage.
- **Logs:** Alloy ships the container logs to Loki (the `docker_host_log_tag` setting). Nothing to add.
- Deploy: `ansible-playbook site.yml --limit monitoring --tags stacks`.

## 8. Notifications into Matrix (later, optional, knowledge only)

Nothing is built now. Alerts keep going to Discord. When wanted:

- **Proxmox:** Datacenter > Notifications > add a "Webhook" target that POSTs to `https://chat.kornoglab.fr/_matrix/client/v3/rooms/<room id>/send/m.room.message/<txn id>` with header `Authorization: Bearer <bot access token>`. Needs a dedicated bot user: a normal account (register it with the token, log in once to get an access token), no appservice and the bot invited to an unencrypted room (a bot cannot read or write encrypted rooms without extra software). The transaction id must differ for each message; check that Proxmox's templates can generate one, otherwise put a small receiver in between.
- **Grafana:** add a webhook contact point to a receiver such as `matrix-alertmanager-receiver` (small Go service, translates the Alertmanager-style webhook into a room message), or `matrix-hookshot` (bridge with generic webhooks, heavier). The receiver would be a third container on the `matrix` guest. Check both projects' current releases when starting.
- Prefer one extra contact point beside Discord, so an outage of the chat server does not silence alerts.

## 9. Steps to apply

All commands from `ansible/` unless noted. Merge this plan first, then do the files in a second PR (`matrix/`, `host_vars/matrix.yml`, role `matrix_backup`, the route, Prometheus lines, README and docs updates).

1. Owner answers (done 2026-12-20): VPN is `wg  Asphodel`; DNS is set in each WireGuard client config (`DNS = 192.168.0.1`), checked at the first VPN test.
2. Files PR: `matrix/{docker-compose.yml,tuwunel.toml,element-config.json,make-secrets.sh}`, `ansible/host_vars/matrix.yml`, inventory entry, role `matrix_backup`, `routes-matrix.yml`, Prometheus edits, new row in `docs/ip-inventory.md` (`.31`, VMID 131) and `docs/homelab.md`.
3. [OWNER] Secrets (YubiKey): `git secret reveal && matrix/make-secrets.sh && git secret add matrix/.env && git secret hide`, then commit `matrix/.env.secret` and `.gitsecret/paths/mapping.cfg`.
4. [OWNER, done 2026-12-20] On Ymir: create the folder `/volume1/data/matrix` (mode like `postgres_backup`; check the mode at apply time).
5. [OWNER] Create the guest and the stack, check mode first (`-K` is orisa's sudo password). Start nothing yet to inspect the files: add `-e compose_stack_autostart=false` the first time:
   ```bash
   ansible-playbook site.yml -K --limit orisa,matrix --check
   ansible-playbook site.yml -K --limit orisa,matrix -e compose_stack_autostart=false
   ```
6. On the guest: `systemctl start matrix`, then `docker logs tuwunel` shows no "unknown option" error (thanks to `error_on_unknown_opts`) and a listener on 8008; `curl -s http://192.168.0.31:8008/_tuwunel/server_version`; `curl -s http://192.168.0.31:8008/.well-known/matrix/client`.
7. Route: `ansible-playbook site.yml --limit rproxy --tags stacks`. [OWNER] Add the two UniFi A records (section 3).
8. Test from the LAN: `https://element.kornoglab.fr` loads with a valid certificate; register `owner` with the token (first user = admin); save the security key; register one test family account; create a room and send a message between the two.
9. [OWNER] Test from a phone on Wi-Fi: Element, then Element X (see section 5). Note the result in this file.
10. Backups: `ansible-playbook site.yml --limit matrix --tags matrixbackup`, run `systemctl start matrix-backup` once and check `/mnt/ymir-matrix/{db,media}` on Ymir. Do the restore test of section 6.
11. Monitoring: `ansible-playbook site.yml --limit orisa,matrix --tags nodeexporter`, then `--limit monitoring --tags stacks`. Stop the stack once and check that the alert reaches Discord.
12. [OWNER] Register the family accounts, give out the token in person, then close registration (section 4). Update `docs/ip-inventory.md`, `docs/homelab.md` and the README table in the same PR.
13. Later: VPN test from outside, then the optional notifications (section 8).

### Rollback

Nothing outside the new guest changes except the route file, two DNS records and the Prometheus lines. To undo: delete `routes-matrix.yml` and redeploy `rproxy`, delete the two UniFi records, revert the Prometheus lines, then `pct stop 131 && pct destroy 131` on orisa and remove the host_vars file and the inventory line. Chat data is lost with the guest unless you keep `/volume1/data/matrix` on Ymir.

## Open questions for the owner

Answered 2026-12-20: VPN `wg  Asphodel` (192.168.3.0/24), VPN DNS is a client-side setting (`DNS = 192.168.0.1` in each WireGuard client config), Ymir folder created and ticked in `ymir-usb`. Still open:

Answered and applied above: server_name (`chat.kornoglab.fr`), `.31` / VMID 131 free, push gateway accepted, sizing (2 users, little media).

3. **Config keys** (`registration.token` from the environment, nesting of the v2 file): confirmed only against the example file, not run. Step 6 checks it; fallback is `token_file`.
4. **Element X login:** password or OIDC? Only a test settles it (step 9).

## Status of the apply (2026-12-20)

| Step | State |
|---|---|
| Files on `feat/matrix` | written, applied |
| `matrix/.env.secret` (registration token, git-secret) | committed |
| UniFi A records `chat` and `element` to `192.168.0.21` | created via API |
| Guest 131 (`-K` play, owner) | created, running |
| Stack `matrix` (tuwunel v2.1.1, element v1.12.38) and `alloy` | enabled and running; no unknown-option error, listener on 8008 |
| Route (`rproxy`) | deployed; `https://chat.kornoglab.fr/_matrix/client/versions` and `https://element.kornoglab.fr` answer 200 from the LAN |
| Monitoring | node target `matrix` and both blackbox probes are `up`. Note: after changing `prometheus.yml` the single-file bind mount goes stale, so `docker restart prometheus` on the monitoring guest was needed (a HUP reload read the old file) |
| Backup | `systemctl start matrix-backup.service` ran: Tuwunel backup id 1 in `/mnt/ymir-matrix/db`, visible on Ymir `/volume1/data/matrix/db` (owner 100000). `media/` is empty because no media exists yet |
| Accounts | `@gart:chat.kornoglab.fr` (first user, admin) and `@chas:chat.kornoglab.fr`, registered by the owner. 2026-12-20: chas made admin with the one-time container `docker compose run --rm --no-deps tuwunel --maintenance --execute "users make-user-admin chas" --execute "server shutdown"` (stack stopped first; same command for gart answered "granted admin privileges"). `users list-users` shows exactly these two accounts |
| Registration | closed 2026-12-20 (`registration.enable = false`); `POST /_matrix/client/v3/register` answers 403 `M_FORBIDDEN` |
| Restore test, Element X / phone test, VPN test, closing registration, alert-reaches-Discord test | not done |

Get the token without printing it in a chat: in your own terminal, from the repo with `matrix/.env` revealed, `grep ^TUWUNEL_REGISTRATION__TOKEN= matrix/.env | cut -d= -f2 | wl-copy` (or `git secret cat matrix/.env`).

Backup role details: `ansible/roles/matrix_backup` (script `matrix-backup`, timer 03:45, failure alert `matrix-failure-notify@` to Discord with the webhook of `nut/discord.env`). The `matrix` play in `site.yml` applies it with `--tags matrixbackup`.

### Admin and registration how-to

- Another admin, when an admin exists: in the admin room, `!admin users make-user-admin <username>`. Without console access: stop the stack (`systemctl stop matrix`), then in `/opt/matrix` run `docker compose run --rm --no-deps -T tuwunel --maintenance --execute "users make-user-admin <username>" --execute "server shutdown"`, then `systemctl start matrix`.
- Temporarily reopen registration for a new user: set `enable = true` under `[global.registration]` in `matrix/tuwunel.toml`, `ansible-playbook site.yml --limit matrix --tags stacks`, register in Element with the token, then set it back to `false` and redeploy. Check with `curl -s -X POST -H 'Content-Type: application/json' -d '{}' https://chat.kornoglab.fr/_matrix/client/v3/register` (403 = closed, 401 with the token flow = open).

### Element on chat.kornoglab.fr (2026-12-20)

The Element Web UI is served at `https://chat.kornoglab.fr/`. In `routes-matrix.yml`, router `matrix-api` (priority 100) sends `/_matrix`, `/_tuwunel` and `/.well-known/matrix` to Tuwunel (`:8008`); router `matrix-element` (priority 10) sends everything else to Element (`:8009`). `element.kornoglab.fr` answers a 301 to `https://chat.kornoglab.fr/` (middleware `element-to-chat`). All routers keep `lan-vpn`. `element-config.json` and `well_known.client` already pointed at `https://chat.kornoglab.fr`, so they did not change. The blackbox probe for Element is now `https://chat.kornoglab.fr/`; the API probe is unchanged. This supersedes the "two names" choice in section 1 and the `element.kornoglab.fr` route in section 3.

## Phone clients (Element X on Android)

- Login: password login works with Element X (tested 2026-12-21). Account provider: `chat.kornoglab.fr`. QR-code login is not available (it needs an OIDC provider; Tuwunel uses password login).
- **Android needs the "Nearby devices" permission** (French: "Appareils à proximité") for Element X, under Settings > Applications > Element X > Permissions. Without it the app cannot open any connection to a LAN address (`192.168.0.21`): it waits, then shows "Impossible de se connecter à ce fournisseur de compte". Nothing reaches Traefik (checked with tcpdump), while Firefox on the same phone works.
- After login, verify the new session (emoji comparison with another session, or the security key).

### Alert bot user

`@alerts:chat.kornoglab.fr` posts Grafana and Proxmox alerts to `#homelab` (unencrypted room). Created 2026-12-21 with the one-time maintenance container (stack stopped first): `docker compose run --rm --no-deps -T tuwunel --maintenance --execute "users create-user alerts <password>" --execute "server shutdown"`, then `systemctl start matrix`. The access token comes from `POST /_matrix/client/v3/login` (password login, device `alert-relay`); the bot joined the room itself (it is open to join). The token is `MATRIX_ACCESS_TOKEN` in `monitoring/matrix-relay.secrets.env`. To rotate it, log in again and log the old device out. Relay and Grafana side: [monitoring.md](monitoring.md#alerts-to-matrix).
