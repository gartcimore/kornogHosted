# Monitoring: runbook

Prometheus, Loki and Grafana on the `monitoring` guest (CT 127, `192.168.0.27`), built from the repo. Plan and decisions: [auth-monitoring-paperless-plan.md](auth-monitoring-paperless-plan.md), Part 2. **Status: written and checked offline (2026-12-18). Nothing has been applied to the lab.** Steps marked [OWNER] are done by you.

## What is built

| Part | Where | What it does |
|---|---|---|
| Guest `monitoring` | `ansible/host_vars/monitoring.yml` | LXC 127, 2 cores, 3 GB RAM, 512 MB swap, 40 GB local disk, start order 4. Docker host like `rproxy` |
| Stack `monitoring` | `monitoring/` | Prometheus (15 days), Loki (14 days), Grafana, `pve-exporter`. Images are pinned in `monitoring/docker-compose.yml`. Data is in Docker volumes on the guest's disk |
| Stack `alloy` | `alloy/` | One log agent per Docker guest (`rproxy`, `jellyfin`, `arr`, and `monitoring` itself). Reads the Docker JSON log files, no Docker socket, pushes to `loki.kornoglab.fr:3100` |
| Role `node_exporter` | `ansible/roles/node_exporter` | `prometheus-node-exporter` from apt on orisa and on every guest, listening on the host's LAN address, port 9100. Tag `nodeexporter` |
| Docker log tag | role `docker_host`, variable `docker_host_log_tag` | Writes the container name into the Docker log files (see "Log tag and its restart" below) |
| Traefik metrics | `rproxy/docker-compose.yml` | `--metrics.prometheus` on entrypoint `metrics`, port 8082 bound to `192.168.0.21` only. Per-route labels are on |
| Grafana route | `rproxy/traefik/dynamic/routes-grafana.yml` | `grafana.kornoglab.fr` to `192.168.0.27:3000`, no forward-auth |
| Secrets script | `monitoring/make-secrets.sh` | Creates `monitoring/.env` and `monitoring/pve.env` without printing anything |

Prometheus and Loki have no Traefik route and no login. Anything on the LAN can query them until the guest firewall exists (known, accepted in the plan).

Scraped: orisa, `rproxy`, `jellyfin`, `arr`, `db`, `monitoring`, `paperless` and `valkey` (node metrics), Traefik, Loki, Prometheus itself, and Proxmox through `pve-exporter`. `zigbee` is not scraped because it is not created yet. Add `192.168.0.24:9100` to `monitoring/prometheus/prometheus.yml` when it is.

Grafana is provisioned from files: datasources (Prometheus, Loki, by DNS name), three dashboards (`Nodes`, `Traefik`, `Docker logs`) and the alerting setup. Anonymous access is off. Grafana's own database can be lost without losing the setup.

## Alerts

All go to the Discord webhook already used by `nut` and `disk_alert`, through one Grafana contact point.

| Rule | Fires when |
|---|---|
| Target down | a `node`, `traefik`, `loki` or `pve` target does not answer for 3 minutes |
| Proxmox guest not running | `pve-exporter` reports an LXC guest as not running for 3 minutes |
| Disk above 85 % | root filesystem of orisa or a guest, 10 minutes |
| Memory above 90 % | 10 minutes |
| Traefik 5xx above 5 % | share of 5xx answers per service, 5 minutes |
| Certificate expires in under 14 days | `traefik_tls_certs_not_after`. No data also alerts, so a missing metric does not hide an expiring certificate |

Not covered: "backup job failed". `pve-exporter` does not report vzdump results. Proxmox's own Discord notification for backups remains the path for that. `disk_alert` and `boot_alert` stay as they are: they work when monitoring is down.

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
