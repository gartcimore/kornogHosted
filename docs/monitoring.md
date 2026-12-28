# Monitoring: runbook

Prometheus, Loki and Grafana on the `monitoring` guest (CT 127, `192.168.0.27`), built from the repo. Plan and decisions: [auth-monitoring-paperless-plan.md](auth-monitoring-paperless-plan.md), Part 2. **Status: written and checked offline (2026-12-18). The stack runs on the lab; the PostgreSQL part was applied and checked on 2026-12-18 (see "PostgreSQL monitoring").** Steps marked [OWNER] are done by you.

## What is built

| Part | Where | What it does |
|---|---|---|
| Guest `monitoring` | `ansible/host_vars/monitoring.yml` | LXC 127, 2 cores, 3 GB RAM, 512 MB swap, 40 GB local disk, start order 4. Docker host like `rproxy` |
| Stack `monitoring` | `monitoring/` | Prometheus (15 days), Loki (14 days), Grafana, `pve-exporter`, `postgres-exporter`, `blackbox-exporter`, `redis-exporter`, `nut-exporter` (own script), `snmp-exporter`. Images are pinned in `monitoring/docker-compose.yml`. Data is in Docker volumes on the guest's disk |
| Stack `alloy` | `alloy/` | One log agent per Docker guest (`rproxy`, `jellyfin`, `arr`, and `monitoring` itself). Reads the Docker JSON log files, no Docker socket, pushes to `loki.kornoglab.fr:3100` |
| Stack `ymir-agents` | `ymir-agents/` | On Ymir (Synology), deployed by the `ymir_stack` role (`--tags ymir`): `node-exporter` (:9100), `cadvisor` (:8089, per-container metrics) and `alloy` (container logs to Loki through the Docker socket, labels `host=ymir`, `container`, `job=docker`). All on the host network, images pinned. Ymir has no Docker `tag` option and we have no root there, hence the socket instead of the JSON files |
| Role `node_exporter` | `ansible/roles/node_exporter` | `prometheus-node-exporter` from apt on orisa and on every guest, listening on the host's LAN address, port 9100. Tag `nodeexporter` |
| Docker log tag | role `docker_host`, variable `docker_host_log_tag` | Writes the container name into the Docker log files (see "Log tag and its restart" below) |
| Traefik metrics | `rproxy/docker-compose.yml` | `--metrics.prometheus` on entrypoint `metrics`, port 8082 bound to `192.168.0.21` only. Per-route labels are on |
| Grafana route | `rproxy/traefik/dynamic/routes-grafana.yml` | `grafana.kornoglab.fr` to `192.168.0.27:3000`, no forward-auth |
| Secrets script | `monitoring/make-secrets.sh` | Creates `monitoring/.env` and `monitoring/pve.env` without printing anything |

Prometheus and Loki have no Traefik route and no login. Anything on the LAN can query them until the guest firewall exists (known, accepted in the plan).

Scraped: orisa, `rproxy`, `jellyfin`, `arr`, `db`, `monitoring`, `paperless` and `valkey` (node metrics), Traefik, Loki, Prometheus itself, and Proxmox through `pve-exporter`. `zigbee` is not scraped because it is not created yet. Add `192.168.0.24:9100` to `monitoring/prometheus/prometheus.yml` when it is.

Ymir is also scraped by `node` (host `ymir`, node-exporter container) and `cadvisor`. drogo (DSM 6, 32-bit, kernel 3.2, no Docker, no root for us) cannot run node_exporter: its CPU, memory, load, network and uptime come from SNMP (module `host_stats`, hand-written from standard MIBs in `monitoring/snmp/snmp.yml`, plus `ucd_memory`) and show as host `drogo` in the main `Nodes` panels, next to the node_exporter hosts (no root filesystem panel for drogo). Dashboard `Containers (Ymir)` shows the cAdvisor series (CPU, memory, network; no per-container disk I/O, DSM's cgroups do not report it). Ymir container logs are in `Docker logs` under host `ymir`.

Grafana is provisioned from files: datasources (Prometheus, Loki, by DNS name, and `PostgreSQL paperless`), six dashboards (`Nodes (orisa, guests and NAS)`, `Containers (Ymir)`, `Traefik`, `Docker logs`, `PostgreSQL (db)`, `Web, UPS, Valkey, NAS`) and the alerting setup. Anonymous access is off. Grafana's own database can be lost without losing the setup.

## Alerts

All go to the Discord webhook already used by `nut` and `disk_alert`, through one Grafana contact point, and also to Matrix (see [Alerts to Matrix](#alerts-to-matrix)).

| Rule | Fires when |
|---|---|
| Target down | a `node`, `traefik`, `loki`, `pve`, `postgres` or `snmp` target does not answer for 3 minutes |
| Proxmox guest not running | `pve-exporter` reports an LXC guest as not running for 3 minutes |
| Disk above 85 % | root filesystem of orisa or a guest, 10 minutes |
| Memory above 90 % | 10 minutes |
| Traefik 5xx above 5 % | share of 5xx answers per service, 5 minutes |
| PostgreSQL not reachable | `pg_up` is 0 (the exporter cannot log in to `db`) for 3 minutes |
| PostgreSQL connections above 80 % of max_connections | `pg_stat_activity_count` against `pg_settings_max_connections`, 5 minutes |
| Web name does not answer | a blackbox probe of a `*.kornoglab.fr` name fails for 5 minutes (no answer, status outside 2xx/3xx after redirects, bad certificate) |
| Web certificate expires in under 14 days | `probe_ssl_earliest_cert_expiry` of a probed name |
| Valkey not reachable | `redis_up` is 0 for 3 minutes |
| NAS volume or RAID not normal | `raidStatus` is not 1 (Synology: 1 normal) for 5 minutes. Needs SNMP, see below |
| NAS disk temperature above 55 C | `diskTemperature`, 10 minutes. Needs SNMP |
| NAS memory above 85 % | Memory used without buffers and cache, from the `ucd_memory` module (`memTotalReal`, `memAvailReal`, `memBuffer`, `memCached`), 10 minutes. Needs SNMP |
| Certificate expires in under 14 days | `traefik_tls_certs_not_after`. No data also alerts, so a missing metric does not hide an expiring certificate |
| Security updates pending for over 36 hours | `apt_upgrades_pending` with a security origin, per host (node_exporter textfile collector). Fires when unattended-upgrades does not apply them. See [security-review-2026-12.md](security-review-2026-12.md) |
| Reboot pending for over 14 days | `node_reboot_required` is 1 for 14 days |

Not covered: "backup job failed". `pve-exporter` does not report vzdump results. Proxmox's own Discord notification for backups remains the path for that. `disk_alert` and `boot_alert` stay as they are: they work when monitoring is down.

## Alerts to Matrix

Alerts also reach the Matrix room `#homelab:chat.kornoglab.fr`, next to Discord (Discord is unchanged).

- **Relay:** `matrix-relay` in `monitoring/docker-compose.yml`, image `metio/matrix-alertmanager-receiver` (small maintained Go service, no custom code). It takes an Alertmanager-format webhook, which Grafana's webhook contact point already sends, and posts it to the room as the bot `@alerts:chat.kornoglab.fr`. Config: `monitoring/matrix-relay/config.yml` (message template, room mapping). The listener is published on the guest's LAN address only (`192.168.0.27:12345`, no Traefik route) and needs basic auth (user `alerts`).
- **Secrets:** `monitoring/matrix-relay.secrets.env` (git-secret, `.secret` committed): `MATRIX_ACCESS_TOKEN` (bot) and `RELAY_PASSWORD` (basic auth). Grafana also reads the file (env_file) for `RELAY_PASSWORD`.
- **Grafana:** contact point `matrix` (webhook to `http://matrix-relay:12345/alerts/homelab`) and a child route with `continue: true` in `policies.yml`, so every alert goes to Discord and Matrix. Test a contact point from the UI (Alerting > Contact points > matrix > Test).
- **Why not Grafana straight to the Matrix API:** the send endpoint needs a unique transaction id per message, a webhook has a fixed URL. The relay makes the id.

### Proxmox (orisa) notifications to Matrix

The relay URL answers from orisa (`curl` with the basic-auth password from a 0600 file: HTTP 200, without auth 401). PVE 9 supports webhook targets. [OWNER] as root on orisa. `RELAY_PASSWORD` is in `/opt/monitoring/matrix-relay.secrets.env` on the monitoring guest; type it at the prompt so it stays out of the shell history:

```bash
read -rs -p 'RELAY_PASSWORD: ' RP; echo
b64() { printf '%s' "$1" | base64 -w0; }
BODY='{"alerts":[{"status":"firing","labels":{"alertname":{{ json title }},"severity":{{ json severity }}},"annotations":{"summary":{{ json message }}}}]}'
pvesh create /cluster/notifications/endpoints/webhook \
  --name matrix-relay --method post \
  --url http://192.168.0.27:12345/alerts/homelab \
  --header "name=Content-Type,value=$(b64 application/json)" \
  --header "name=Authorization,value=$(b64 '{{ secrets.auth }}')" \
  --secret "name=auth,value=$(b64 "Basic $(printf 'alerts:%s' "$RP" | base64 -w0)")" \
  --body "$(b64 "$BODY")"
pvesh create /cluster/notifications/matchers --name matrix-all --target matrix-relay \
  --comment 'All notifications (backups, replication, fencing, updates) to Matrix'
unset RP
pvesh create /cluster/notifications/targets/matrix-relay/test
```

The matcher has no filter, so every severity goes to Matrix: backup results (`info` when they succeed), replication, fencing and package updates. To keep only problems, add `--match-severity warning,error,unknown`. The last command sends a test message to `#homelab`. The same is available in the web UI: Datacenter > Notifications. If a message arrives as an escaped blob, check the body template (Handlebars `json` helper) in the target's settings.

## PostgreSQL monitoring

Applied 2026-12-18 (`--limit db --tags postgres`, then `--limit monitoring --tags stacks`).

- **Role `monitoring` on `db`.** Login role, member of `pg_monitor`, allowed only from `192.168.0.27` over TLS (`pg_hba.conf`: databases `postgres` and `paperless`). Defined in `ansible/host_vars/db.yml` under `postgres_server_readers` (a list the `postgres_server` role reads next to `postgres_server_services`).
- **Rights on `paperless`.** `CONNECT` on the database, `USAGE` on the `public` schema, `SELECT` on all its tables and, through default privileges for the role `paperless`, on tables created later by migrations. Chosen over `pg_read_all_data` because that role would also open `infisical` and `authelia` (and any future database). Within `paperless` the role can read every table, including Paperless's own user and mail-account tables: the datasource password is as sensitive as the Paperless data.
- **postgres-exporter** (`v0.21.1`, compose service in `monitoring/`) connects to `db.kornoglab.fr:5432` with `sslmode=verify-full` against the container's system CA bundle (the Let's Encrypt wildcard). Prometheus job `postgres`, label `host=db`.
- **Grafana datasource `PostgreSQL paperless`** (uid `postgres-paperless`), same role, `verify-full`. Dashboard `PostgreSQL (db)`: `pg_up`, connections against `max_connections`, size per database, transactions, and an SQL panel with Paperless documents added per month.
- **Password.** One value, `PG_PASSWORD_MONITORING` in `postgres/db-passwords.env` (sets the role) and `PG_MONITORING_PASSWORD` in `monitoring/.env` (exporter and Grafana). `monitoring/make-secrets.sh` creates the first and copies it to the second. Both files are git-secret encrypted.
- **Limit.** Check mode of the `postgres` tag stops at the reader role tasks, because the role does not exist yet. Run without `--check` the first time.

## Web probes, Valkey, UPS, NAS (SNMP)

Applied 2026-12-18 (`--limit valkey`, then `--limit monitoring --tags stacks`). Dashboard `Web, UPS, Valkey, NAS`.

- **Blackbox** (`prom/blackbox-exporter:v0.30.0`, `monitoring/blackbox/blackbox.yml`, module `http_2xx`): follows redirects, accepts 2xx and 3xx, checks the certificate. Job `blackbox` probes the 13 names of `rproxy/traefik/dynamic/routes-*.yml` (`qbt` is an alias of `qbittorrent` and is skipped). A new Traefik route needs a line in `monitoring/prometheus/prometheus.yml`. All 13 probes answered `probe_success=1` on first run. The earliest certificate had 67 days left.
- **Valkey** (`oliver006/redis_exporter:v1.100.0`, job `valkey`): connects as ACL user `monitoring` to `valkey.kornoglab.fr:6379`. The user has no keys and no channels (`resetkeys resetchannels`) and the commands `-@all +ping +info +config|get +client|list +client|id +client|setinfo +client|setname +slowlog|get +latency|latest +hello`. `-@all` comes first because `info`, `config|get`, `client|list` and `slowlog|get` are in `@dangerous` or `@admin`, so the form `... -@dangerous` would remove them. Checked: `GET`, `SET`, `CONFIG SET` and `FLUSHALL` answer `NOPERM`. The role `valkey_server` now takes a user with `commands` instead of `key_prefix`. Applying restarted Valkey. Password: `VALKEY_PASSWORD_MONITORING` in `valkey/users.env`, copied to `REDIS_MONITORING_PASSWORD` in `monitoring/.env` by `monitoring/make-secrets.sh`.
- **UPS** (`nut-exporter`, job `nut`, UniFi UPS `192.168.0.138:3493`, name `ups`; no login, no secret): metrics `network_ups_tools_*` (charge, runtime, load, voltages, `ups_status{flag}`). The ready-made exporters do not work against this server: `druggeri/nut_exporter` 3.3.0 sends `LIST CLIENT ups`, which the server rejects with `ERR INVALID-ARGUMENT`, and then waits until timeout. `hon95/prometheus-nut-exporter` 1.2.1 fails on the `OK ` prefix of the `VER` reply. So the service runs `monitoring/nut/nut_exporter.py` (standard library, about 70 lines, `LIST VAR` only) in a pinned `python:3.13.18-alpine`. **No UPS alert rules**, by the owner's decision: the NAS units and orisa already alert on power events.
- **SNMP** (`prom/snmp-exporter:v0.31.0`, job `snmp`, module `synology`, auth `synology_v3`): `monitoring/snmp/snmp.yml` holds the `synology` module copied unchanged from the v0.31.0 release file and our own SNMPv3 auth (user `monitoring`, authPriv, SHA and AES). The passwords come from `SNMP_AUTH_PASSWORD` and `SNMP_PRIV_PASSWORD` in `monitoring/.env` (random, made by `monitoring/make-secrets.sh`, expanded by `--config.expand-environment-variables`). Live since 2026-12-18 on ymir and drogo. Job `snmp` asks for the modules `synology` and `ucd_memory` (the second one copied unchanged from the same release file). Synology's `memUtilization` is not used: it equals memory used without cache on ymir (8 for 8.8 % computed), but drogo does not answer it.

### SNMP on the NAS units (done 2026-12-18)

The owner enabled SNMPv3 on both units. The steps are kept for a rebuilt NAS.

Checked read-only on 2026-12-18: on ymir (`192.168.0.54`) and drogo (`192.168.0.44`) `snmpd` runs but listens on `127.0.0.1:161` only (`udp:127.0.0.1:161,tcp:127.0.0.1:161`), and SNMP v2c and v3 probes from the monitoring guest get no answer (the exporter logs `connection refused`). So SNMP is off for the LAN, and no default community is in use. On each NAS, in DSM:

1. Control Panel > Terminal & SNMP > SNMP tab: tick "Enable SNMP service" and "SNMPv3 service".
2. User name `monitoring`. Protocol: SHA for authentication, AES for privacy. Authentication password and privacy password: the values of `SNMP_AUTH_PASSWORD` and `SNMP_PRIV_PASSWORD` in `monitoring/.env` (copy them from there, they are not shown anywhere else). Leave SNMPv1/v2c off.
3. Control Panel > Security > Firewall: allow UDP 161 only from `192.168.0.27`.
4. Check from the monitoring guest: Prometheus `http://prometheus.kornoglab.fr:9090/targets`, job `snmp`, both targets `UP`, and `raidStatus` returns a value.
5. `snmp` is in the job list of the "Target down" rule.

## [OWNER] Before applying

1. **DNS (UniFi).** `prometheus.kornoglab.fr` and `loki.kornoglab.fr` to `192.168.0.27`. `grafana.kornoglab.fr` to `192.168.0.21` (Traefik, same as the other names). Grafana's datasources and Alloy use these names, so create them first.
2. **Proxmox API token (read-only).** On orisa, as root:
   ```bash
   pveum user add monitoring@pve
   pveum acl modify / --users monitoring@pve --roles PVEAuditor
   pveum user token add monitoring@pve prometheus --privsep 0
   ```
   `--privsep 0` makes the token share the user's permissions (PVEAuditor, read-only). The token value is shown once. If you prefer privilege separation, also run `pveum acl modify / --tokens 'monitoring@pve!prometheus' --roles PVEAuditor`.
3. **Secrets.** From the repo root:
   ```bash
   git secret reveal                  # brings back nut/discord.env, arr/.env, ...
   monitoring/make-secrets.sh         # asks for the token value, prints no secret
   git secret add monitoring/.env monitoring/pve.env
   git secret hide                    # needs the YubiKey
   git add .gitsecret/paths/mapping.cfg monitoring/.env.secret monitoring/pve.env.secret
   git commit -m "monitoring: add the encrypted secrets files"
   ```
   The Grafana admin password is in `monitoring/.env` (key `GF_SECURITY_ADMIN_PASSWORD`). Copy it from there for the first login.

## [OWNER] Apply

Always look first (`--check`). `-K` asks for the sudo password on orisa. Run from `ansible/`, after `git secret reveal`.

1. Create the guest. The first run uses root, as for any new guest ([ansible/README.md](../ansible/README.md), "Adding a guest"):
   ```bash
   ansible-playbook site.yml -K --limit orisa,monitoring --check --diff
   ansible-playbook site.yml -K --limit orisa,monitoring
   ansible-playbook site.yml -K --limit monitoring --tags access -e guest_connect_user=root
   ```
   A dry run cannot show everything for a guest that does not exist yet.
2. Docker, the stacks and node metrics on the new guest:
   ```bash
   ansible-playbook site.yml -K --limit monitoring --tags docker,stacks,nodeexporter --check --diff
   ansible-playbook site.yml -K --limit monitoring --tags docker,stacks,nodeexporter
   ```
3. Node metrics on orisa and the existing guests. This installs a package and changes no running service:
   ```bash
   ansible-playbook site.yml -K --tags nodeexporter --check --diff
   ansible-playbook site.yml -K --tags nodeexporter
   ```
4. Traefik metrics and the Grafana route (restarts Traefik, a few seconds without HTTPS):
   ```bash
   ansible-playbook site.yml -K --limit rproxy --tags stacks --check --diff
   ansible-playbook site.yml -K --limit rproxy --tags stacks
   ```
   The routes are picked up by Traefik's file watcher. The new `--metrics` flags and the port need the container recreated: if the dry run shows the compose file changed and `docker ps` on `rproxy` does not list `192.168.0.21:8082`, run `cd /opt/rproxy && docker compose up -d` on the guest.
5. Log tag and the log agents on `rproxy`, `jellyfin` and `arr`: see the next section. Do this last, at a quiet time.

## Log tag and its restart

Docker writes each container's output to a JSON file that carries the container ID. With the log option `tag` set to `{{.Name}}`, every line also carries the container name (field `attrs.tag`), which Alloy turns into the label `container`. The role writes `/etc/docker/daemon.json` with that option when `docker_host_log_tag: true` is set for a guest. It is off by default and does nothing when off, so existing guests are not changed unless their `host_vars` file says so. This branch sets it for `rproxy`, `jellyfin`, `arr` and `monitoring`.

What it changes on a running guest:

- The role restarts the Docker daemon. Docker here has no `live-restore`, so **every container on that guest stops and starts again** (`restart: unless-stopped` and the stack units bring them back). Expect a few seconds of outage on `rproxy` (all HTTPS), about a minute on `arr` (gluetun has to reconnect the VPN before qBittorrent is healthy), and a Jellyfin stream interruption.
- A container keeps the logging settings it was created with. The tag appears only on containers created after the restart. Recreate each stack once:
  ```bash
  # rproxy (on the guest)
  cd /opt/rproxy && docker compose up -d --force-recreate
  # jellyfin (on the guest)
  cd /opt/jellyfin && docker compose up -d --force-recreate
  # arr: its stack is a systemd unit, a restart removes and recreates the containers
  sudo systemctl restart arr
  ```
  Lines logged before that carry only `container_id` (always present as a label), so nothing is lost, they are just harder to search.
- The role owns `/etc/docker/daemon.json` on these guests. Nothing else wrote it when the guests were built. If you add other daemon options later, put them in `ansible/roles/docker_host/templates/daemon.json.j2`.
- The json-file driver has no size limit set (Docker's default). Not changed here. Setting `max-size` and `max-file` in the same template is a separate decision.

Apply order for these three guests, one at a time, with a dry run first:

```bash
ansible-playbook site.yml -K --limit jellyfin --tags docker,stacks --check --diff
ansible-playbook site.yml -K --limit jellyfin --tags docker,stacks
# then the recreate command above, then rproxy and arr the same way
```

If the names turn out unusable in Loki, the next step in the plan is option C (a read-only Docker socket proxy). Remove the `docker_host_log_tag` lines to stop using the tag. The `daemon.json` file stays until you delete it by hand and restart Docker.

Changing a file of a stack (`monitoring/`, `alloy/`) and running `--tags stacks` again restarts that stack's unit, so the change applies.

## Checks after applying

1. `https://grafana.kornoglab.fr` loads with a valid certificate. Log in as `admin`. Connections > Data sources: Prometheus and Loki both pass "Save & test".
2. Prometheus `http://prometheus.kornoglab.fr:9090/targets`: all targets `UP` (node on six hosts, traefik, loki, pve).
3. Dashboards (folder Homelab): `Nodes` shows orisa and each guest, `Traefik` shows request rates and the certificate's days left.
4. `Docker logs` shows lines per container. In Explore, `{job="docker", container="traefik"}` returns lines from `rproxy`. If `container` is empty, the tag did not reach the files: `docker inspect <name> --format '{{.HostConfig.LogConfig}}'` should list `tag`, and `tail -1 /var/lib/docker/containers/<id>/<id>-json.log` should contain `"attrs":{"tag":"<name>"}`.
5. Alerting > Alert rules: six rules in `homelab`, contact point `discord` (use "Test"). Stop a guest (for example `pct stop 122`): "Proxmox guest not running" and "Target down" reach Discord after about 3 minutes. Start it again.
6. After 7 days: record the disk use of `monitoring` and the RAM of orisa (`free -m`) in the plan, and adjust the retention if needed.

## Not verified yet

Checked offline on 2026-12-18 with the pinned versions: `ansible-playbook site.yml --syntax-check` and `ansible-lint`, `promtool check config` and `check rules` on the Prometheus file and every PromQL expression, Loki `-verify-config`, `alloy validate`, Alloy run against fake JSON log files (labels `host`, `container`, `container_id`, `stream` come out as written), Grafana 13.4.0 started with the provisioning folder (datasources, three dashboards, six rules and the Discord contact point load without error). Docker was not available for `docker compose config`, so the compose files were only parsed as YAML.

Not run, because it needs the lab: the real Docker `tag` output, the `pve-exporter` login (the token), the Prometheus scrape of the live targets, the alert queries against real data (metric names `pve_up`, `pve_guest_info` and `traefik_tls_certs_not_after` are taken from the exporters' documentation), the dashboards with data, and any `--check` of the playbook against the real hosts.
