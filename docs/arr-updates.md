# Updating the arr stack

Status: plan and draft. Nothing in this document has been applied. Measured on the `arr` guest (CT 123, `192.168.0.23`) on 2026-12-21, read-only.

## Summary

- **Gap.** 6 of 11 images are behind. Only Homarr (2.13.1 to 2.17.1, four minors, one with a database migration) and Prowlarr (3.0.2 to 3.1.0) change the application version. The others are linuxserver.io rebuilds of the same application version (new base image, OS patches). Seerr, gluetun, calibre-web-automated, the watchdog and Alloy are current.
- **Approach.** Pin every image to `tag@digest` in `arr/docker-compose.yml` (this repo, not parr). Renovate opens one PR per week. You apply from the branch with Ansible, then merge (your apply-then-merge habit). No updater runs on the guest and none gets the Docker socket.
- **Catch-up.** Three steps, about 45 minutes of work and 2 to 4 minutes of downtime per step (the whole stack restarts, because `arr.service` runs `docker compose up`).

## 1. Inventory

How it is deployed: `/opt/parr` is a git checkout of `gartcimore/parr`, detached at `f31e9d7`, which is `origin/main` today (pinned by `compose_stacks[0].version` in `ansible/host_vars/arr.yml`). The only local difference is the untracked `docker-compose.override.yml` copied by Ansible. This changes with the migration at the end of this document: after it, Ansible copies `arr/docker-compose.yml` and `.env` to `/opt/parr` and there is no checkout and no override. `/opt/parr` is owned by `root`, not by heimdall (no such user on this guest). `arr.service` runs `docker compose up` in `/opt/parr`, `Restart=always`. Nothing else updates the stack: no timer, no cron, no Watchtower. The containers were last recreated on 2026-12-18.

`.env` key names (values not read): `COMPOSE_PROFILES`, `TZ`, `DATA_DIR`, `DOCKER_CONFIG_DIR`, `INSTALL_TYPE`, `HOSTNAME`, `DOMAIN`, `CERTS_DIR`, `HOMARR_SECRET_KEY`, `VPN_TYPE`, `SERVER_COUNTRIES`, `OPENVPN_USER`, `OPENVPN_PASSWORD`, `WIREGUARD_PRIVATE_KEY`, `GLUETUN_API_KEY`, `QBT_API_KEY`, `QBT_AUTH_MODE`, `QBT_USER`, `QBT_PASS`.

Data: `/docker/appdata/<app>` on the guest root disk (1.3 GB, 13 GB free), media on the Ymir and drogo mounts. The compose files use `:latest` for 9 of 11 images, so the running version is whatever the last `pull` fetched. Docker uses the containerd image store, so the image ID equals the registry's manifest-list digest. That is why the pins below match the running images exactly.

| Service | Image, running (built) | Newest you can pull today | Gap | Risk |
|---|---|---|---|---|
| Sonarr | `linuxserver/sonarr` 4.0.20.3014-ls5 (2026-11-14) | 4.0.20.3014-ls10 (12-19) | same app, 5 rebuilds | Low. Upstream v5 is alpha only; `latest` stays on v4 |
| Radarr | `linuxserver/radarr` 7.0.3.10918-ls328 (11-16) | 7.0.3.10918-ls331 (12-14) | same app, 3 rebuilds | Low. Upstream 7.1.2 (12-20) is not on linuxserver `latest` yet; wait for it |
| Prowlarr | `linuxserver/prowlarr` 3.0.2.5780-ls169 (11-16) | 3.1.0.5799-ls173 (12-16) | 1 minor | Low to medium. Upstream 3.2.1 (12-20) not on linuxserver yet. Check Prowlarr to Sonarr/Radarr sync after |
| Lidarr | `linuxserver/lidarr` 3.1.6.5079-ls48 (11-11) | 3.1.6.5079-ls53 (12-16) | same app, 5 rebuilds | Low |
| Bazarr | `linuxserver/bazarr` v1.6.2-ls372 (11-11) | v1.6.3-ls377 (12-13) | 1 patch | Low |
| qBittorrent | `linuxserver/qbittorrent` 5.3.0_v2.1.2-ls487 (11-08) | 5.3.1_v2.1.3-ls495 (12-20) | 1 patch | Low to medium. Shares gluetun's network namespace; recreate it together with gluetun |
| Seerr | `seerr-team/seerr` v3.5.2 (11-12) | v3.5.2 | none | none |
| Homarr | `homarr-labs/homarr` v2.13.1 (11-14) | v2.17.1 (12-19) | 4 minors | **Medium**. 2.17.0 migrates the database and the release notes ask for a backup of the database and encryption key. Rollback means restoring that backup. Mounts the Docker socket read-write |
| Gluetun | `qmcgaw/gluetun` v3.41.3 (07-30) | v3.41.3 (`v3.41.4-rc2` exists, not stable) | none | none. The `latest` tag is a rolling build of main and was rebuilt today: do not use it |
| gluetun-qbt-watchdog | `brunoorsolon/gluetun-qbt-watchdog` `main` build of 10-25 | 2.1.1 (10-25) | none (the tag was cut 3 minutes after the running build) | Low. Mounts the Docker socket read-write |
| Calibre-Web-Automated | `crocodilestick/calibre-web-automated` v4.0.8 (09-28) | v4.0.8 | none | none |
| Alloy (own stack, pinned) | `grafana/alloy` v1.23.0 | v1.23.0 | none | none |

Running application versions, read through the apps' own API with the key held in a shell variable: Sonarr 4.0.20.3014 (DB migration 217), Radarr 7.0.3.10918 (243), Lidarr 3.1.6.5079 (81), Prowlarr 3.0.2.5780, Bazarr v1.6.2, Seerr 3.5.2, Homarr 2.13.1 (`/app/package.json`). Gluetun and qBittorrent are running and healthy, 0 restarts.

Backups found:

| What | Where | Newest |
|---|---|---|
| Sonarr, Radarr, Lidarr, Prowlarr zip backups | `/docker/appdata/<app>/Backups/scheduled` (Prowlarr: `prowlarr/data/Backups/scheduled`) | weekly: Sonarr 12-20, Radarr 12-15, Lidarr 12-19, Prowlarr 12-20 |
| Bazarr | `/docker/appdata/bazarr/backup` | weekly, 12-20 03:00 |
| Seerr, Homarr, qBittorrent, gluetun | none of their own | covered only by vzdump |
| vzdump of CT 123 | nightly 02:00, storage `ymir-backup`, keep 7 daily / 4 weekly / 3 monthly (from `docs/orisa-proxmox-setup.md`) | **not verified**: `gart` on orisa has no sudo without a password and cannot read `/etc/pve` or the NFS dump folder. Check in the Proxmox UI (Backup job, last run) |

Not covered by the app zips: the `.env`, Homarr and Seerr data. `arr/.env` is in this repo (git-secret) and `HOMARR_SECRET_KEY` is in it. Homarr's database needs the key to read its stored secrets, so keep both.

## 2. Options for keeping it updated

| Option | State in 2026 | Fit |
|---|---|---|
| Watchtower `containrrr/watchtower` | [Archived](https://github.com/containrrr/watchtower), last release v1.7.1 on 2023-11-11 | No |
| Watchtower fork `nicholas-fedor/watchtower` | [Active](https://github.com/nicholas-fedor/watchtower), pushed 2026-12-21 | Needs the Docker socket read-write, updates unattended, no link to a backup or to the Sonarr migration. No |
| Diun, What's Up Docker | [Diun](https://github.com/crazy-max/diun) and [WUD](https://github.com/getwud/wud) active. Notify only | A new container to maintain. WUD wants the socket. Renovate does the same job in git |
| Renovate on the repo | [Docker Compose manager](https://docs.renovatebot.com/modules/manager/docker-compose/), [digest pinning](https://docs.renovatebot.com/docker/), [regex versioning](https://docs.renovatebot.com/modules/versioning/regex/) for linuxserver tags | **Chosen.** Nothing runs on the guest, every update is a reviewable diff, rollback is `git revert` |
| systemd timer running `docker compose pull && up -d` | Own code | Same risk as Watchtower with more code to own. Only the read-only metrics part is kept (section 5) |

Renovate runs as the [Mend Renovate GitHub app](https://github.com/apps/renovate) (free, hosted, nothing to maintain) or self-hosted. The app is the default here: `kornogHosted` and `parr` are public, so the app needs no token from you.

Facts the choice rests on:

- Sonarr and Radarr migrate their SQLite database forward on start, and a newer database does not open in an older release. Rollback after a migration means restoring the app zip or the vzdump. So every update needs a backup first, and nothing may update by itself at night.
- linuxserver tags look like `4.0.20.3014-ls10`, `v1.6.3-ls377` and `5.3.1_v2.1.3-ls495`. Renovate does not understand them by default; `renovate.json` carries a regex versioning rule per shape (tested against real tags). Rebuilds (`-lsN`) count as patch updates.
- `qbittorrent` uses `network_mode: service:gluetun`. Recreating gluetun alone leaves qBittorrent without a network until it is recreated too. A full `systemctl restart arr` does both.
- Homarr ships a minor release about every week and several have migrations, so it gets its own PR, a `needs-backup` label and no grouping.
- The Docker socket: Homarr and the watchdog already mount it read-write (a root-equivalent on the guest). No updater is added. If you ever want Homarr's Docker widget without write access, add the `socket-proxy` service of parr's compose file (`tecnativa/docker-socket-proxy`, `POST=0`) back to `arr/docker-compose.yml`; the imported file no longer has it.

## 3. One-time catch-up

Order, by risk. Run each step as its own change, so a problem points at one cause.

| Step | Bump | Why this order | Downtime |
|---|---|---|---|
| 1 | Sonarr, Radarr, Lidarr, Bazarr (rebuilds and the Bazarr patch) | App versions do not move or move by a patch | one stack restart |
| 2 | qBittorrent 5.3.1 and Prowlarr 3.1.0 | Prowlarr is the only application minor; qBittorrent restarts the VPN path | one stack restart |
| 3 | Homarr 2.17.1 | Database migration, own backup | one stack restart |

Each step is one branch (Renovate's PR, or an edit by hand) with the new tag and digest in `arr/docker-compose.yml`. Find digests with `docker buildx imagetools inspect <image>:<tag>` or on the registry page. Do not use `:latest`.

### Pre-checks (before each step)

1. From the Proxmox UI, Backup job: the last nightly run of CT 123 succeeded and is less than 24 hours old. If not, take one now on orisa as root: `vzdump 123 --mode snapshot --storage ymir-backup --compress zstd` (`/etc/vzdump.conf` already has `tmpdir: /var/tmp`). Takes a few minutes, 11 GB used.
2. Nothing is importing or downloading: qBittorrent has no active torrents, the Sonarr and Radarr queues are idle (Activity tab).
3. App-level backups. Sonarr, Radarr, Lidarr (`v1`), Prowlarr: System, Backup, **Backup Now** (or the API below). Bazarr: System, Backups, Backup now. Check the new zip appears with today's date:
   ```bash
   ssh gart@192.168.0.23 'sudo ls -t /docker/appdata/sonarr/Backups/manual | head -1'
   ```
   API variant, the key never leaves the shell variable (`sonarr` and `radarr` serve under `/sonarr` and `/radarr`, Prowlarr has no base path):
   ```bash
   K=$(sudo sed -n 's:.*<ApiKey>\(.*\)</ApiKey>.*:\1:p' /docker/appdata/sonarr/config.xml)
   curl -s -X POST -H "X-Api-Key: $K" -H 'Content-Type: application/json' \
        -d '{"name":"Backup"}' http://localhost:8989/sonarr/api/v3/command >/dev/null; unset K
   ```
4. Step 3 only: stop Homarr, copy its data and the key file, restart it. `sqlite3` is not installed on the guest, so a stopped copy is the safe way.
   ```bash
   sudo docker stop homarr
   sudo cp -a /docker/appdata/homarr /docker/appdata/homarr.bak-$(date +%F)
   sudo docker start homarr
   ```
   `HOMARR_SECRET_KEY` is already saved in `arr/.env` (git-secret). Check that `git secret reveal` works on your machine before the step.
5. Free disk: 13 GB free, each step adds under 1 GB of image layers. Do not prune old images until the update is judged good (they are the rollback).

### Apply (from the feature branch, then merge)

On your machine, in the worktree of the branch with the new pins:

```bash
cd ansible
# 1. Copy the new files only. The stack keeps running with the old images.
ansible-playbook site.yml --limit arr --tags stacks -e compose_stack_autostart=false --check --diff
ansible-playbook site.yml --limit arr --tags stacks -e compose_stack_autostart=false
# 2. Pull the new images while the stack still serves (no downtime).
ssh gart@192.168.0.23 'cd /opt/parr && sudo docker compose pull'
# 3. Restart the stack on the new images (this is the downtime: 2 to 4 minutes,
#    gluetun must be healthy before qBittorrent starts).
ssh gart@192.168.0.23 'sudo systemctl restart arr'
```

Then merge the branch to `main`.

### Verification (each step)

```bash
ssh gart@192.168.0.23 'sudo docker ps --format "{{.Names}} {{.Status}}"; sudo systemctl start arr-image-metrics 2>/dev/null; sudo journalctl -u arr -n 40 --no-pager'
```

All 11 containers `Up`, gluetun and Homarr `healthy`, `arr.service` active.

| Check | How |
|---|---|
| Versions | Sonarr, Radarr, Lidarr: `curl -s -H "X-Api-Key: $K" http://localhost:<port>/<app>/api/v3/system/status \| jq -r .version` with `K` read from `config.xml` as above (Lidarr uses `v1`, ports 8989, 7878, 8686). Prowlarr `:9696/api/v1/system/status`. Seerr `curl -s localhost:5055/api/v1/status`. Homarr `curl -s localhost:7575/api/health/live` |
| Logs | `sudo docker logs --since 10m <name> 2>&1 \| grep -iE 'error\|fatal\|migrat'`. Read it on the guest, do not paste it anywhere: arr logs can contain URLs |
| VPN path | `sudo docker exec gluetun wget -qO- https://ipinfo.io/ip` returns the VPN address, not your home IP. qBittorrent UI loads and the watchdog log shows no restart loop |
| Prowlarr to arr sync | Prowlarr, Settings, Apps: **Test** on Sonarr, Radarr, Lidarr is green. Then Indexers: **Sync App Indexers**; the indexer count in Sonarr and Radarr is unchanged |
| Sonarr, Radarr to download client | Settings, Download Clients, Test qBittorrent. Settings, Indexers, Test all |
| Bazarr | Settings, Sonarr and Radarr, Test |
| Seerr | Settings, Services: Test Sonarr and Radarr. Request page loads |
| Homarr | Boards load, Sonarr and Radarr widgets show data (their keys are in its database), Docker widget lists containers |
| Home Assistant morning brief | Developer tools, Actions: run the `rest_command` the morning brief uses, expect HTTP 200 (it calls Sonarr and Radarr with the rotated keys, see `docs/security-notes.md`) |
| Monitoring | No new alert in Discord during the next 15 minutes. Grafana: `Target down` and `Traefik 5xx` stay quiet (a 2 to 4 minute restart is shorter than the `for` of the Traefik rule) |

### Rollback

- No migration happened (Bazarr, qBittorrent, rebuilds): `git revert` the pin commit, then the same three apply commands. The old images are still on the guest, so step 2 downloads nothing.
- An app logged a migration: the old release will not open the new database. Stop the stack, restore that app's zip from `Backups/scheduled` (System, Backup, Restore, or unzip over `<app>.db` and `config.xml`), then revert the pin and restart. If that fails, restore CT 123 from the vzdump taken in the pre-checks (Proxmox UI, `ymir-backup`, Restore; restore tested on 2026-11-16 for `rproxy`).
- Homarr: stop it, `sudo rm -rf /docker/appdata/homarr`, `sudo mv /docker/appdata/homarr.bak-<date> /docker/appdata/homarr`, revert the pin, start. Later board edits are lost.

Time: about 15 minutes per step with the checks (backups 5, apply 5, verification 5), 45 minutes in total, three separate downtimes of 2 to 4 minutes. Do it in the evening, outside the Jellyfin and download peaks.

## 4. Ongoing approach

| Frequency | What | Who |
|---|---|---|
| Weekly (Monday, before 08:00 Paris) | Renovate opens PRs against `main`: one group for the rebuilds and patches of the five apps, one for gluetun, qBittorrent and the watchdog, one each for Homarr and Seerr, and Alloy. Releases younger than 3 days are skipped | automatic |
| Weekly, when PRs exist | Read the PR (it links the release notes). Run the pre-checks, apply from the PR branch (section 3, apply), verify, merge | you, about 15 minutes |
| Major versions (for example Sonarr v5, Gluetun v4) | Not proposed until you tick the item in the Renovate "Dependency Dashboard" issue | you |
| Daily 06:30 | `arr-image-metrics.timer` writes image age and "changed but not applied" per container for Prometheus (read-only) | automatic |
| Once per quarter | Compare `arr/docker-compose.yml` with the new commits of `gartcimore/parr` (`git diff f31e9d7..main -- docker-compose.yml` in a clone) and port what you want by hand. The file is a copy, parr does not update it | you |

What is automatic: finding updates, opening and labelling PRs, the metrics and the alerts. What needs you: everything that changes the guest. This is on purpose: you apply first, then merge, and a Sonarr or Radarr migration cannot be undone by a revert.

Why no automerge: a merge changes nothing on the guest (Ansible is applied by hand), so automerge would only mean `main` runs ahead of the lab. Turn it on later for the rebuild group (`"automerge": true` in that rule) if you want `main` to follow the registry and are happy to apply it afterwards.

Notification: Renovate PRs reach you through GitHub (mail, mobile app). For Discord, add a GitHub webhook to the repo (Settings, Webhooks) with the Discord channel URL plus `/github`, event "Pull requests" only. That URL is a secret: paste it only in GitHub.

## 5. Monitoring

Draft, not applied:

- Role `ansible/roles/stack_image_metrics` installs `/usr/local/sbin/stack-image-metrics` and a daily timer (`arr-image-metrics`). The script only runs `docker compose config`, `docker compose ps`, `docker inspect` and `docker image inspect`. It never pulls or restarts. It writes `arr_container_image_age_days`, `arr_container_image_pending` (running image differs from the compose file), `arr_container_unhealthy` and a timestamp to `/var/lib/prometheus/node-exporter/arr_images.prom`, which node_exporter already serves (`apt.prom` sits there).
- Play in `ansible/site.yml`, tags `imagemetrics, never`: it runs only when asked: `ansible-playbook site.yml --limit arr --tags imagemetrics`.
- `monitoring/grafana/provisioning/alerting/rules-arr-updates.yml`, same Grafana rule format and Discord route as `rules.yml`: image older than 75 days (skips gluetun, the watchdog and calibre-web-automated, whose upstreams release rarely), image changed but not applied for 30 minutes (a failed deploy), container not running or unhealthy for 15 minutes, metrics file not refreshed for 2 days. `noDataState: OK`, so nothing fires until the role runs.
- "N days behind upstream" is Renovate's job: an open PR older than a week is the signal. A Renovate run that fails shows in the Dependency Dashboard issue.
- Limit: the unit runs once a day, so a broken update shows within 24 hours by the alert, and immediately only if you start it by hand (`sudo systemctl start arr-image-metrics`, part of the verification). Docker restart counts and instant container-down alerts are not in the stack today; add cAdvisor or the Docker metrics endpoint if you want them.

## 6. Three-expert note

| | Choice: Renovate PR, apply by hand, pinned `tag@digest` | Alternative: Watchtower-style unattended pull |
|---|---|---|
| Security | The fix for a CVE arrives as a reviewable PR within a week. Digests stop a moved tag from changing the lab silently. No new component holds the Docker socket. Cost: a vulnerable image stays until you apply | Faster patching, but a root-equivalent socket for a third-party container, and a poisoned tag lands unreviewed |
| Homelab | Fits what you already do: Ansible, a branch, apply, merge. `git revert` is the rollback. The owner pins Traefik and Jellyfin the same way. Cost: about 15 minutes a week | Nothing to do until it breaks. It breaks on a Sonarr migration or a gluetun and qBittorrent restart order |
| DevOps | The repo is the single source of truth, the diff is reviewed, the upgrade path (pre-pull, restart, verify, rollback) is written down. The metrics prove what runs against what is declared. Cost: Renovate config to keep, regex versioning for linuxserver tags | Less code at first, no rollback, no record of what ran |

Verdict of all three: weekly PRs plus a manual apply. Revisit automerge for the rebuild group after three clean months.

## 7. What is in this branch

| File | What |
|---|---|
| `arr/docker-compose.yml` | 11 image pins at the running `tag@digest`. Applying it recreates the containers once (the image string changes) but not their versions. The watchdog is pinned to the running `main` build by digest (`latest@sha256:077db14a…`), so nothing changes version |
| `renovate.json` | Compose manager on `arr/` and `alloy/` only, weekly schedule, regex versioning, grouping, `needs-backup` label, no automerge. Passes `renovate-config-validator` |
| `ansible/roles/stack_image_metrics/`, `ansible/site.yml` | Read-only metrics, opt-in. `ansible-playbook --syntax-check` passes, the script was run against a stubbed `docker` only |
| `monitoring/grafana/provisioning/alerting/rules-arr-updates.yml` | 4 alert rules, YAML parses. Not loaded in Grafana |

Not done: nothing applied, no Renovate app installed, no webhook, no check of the real vzdump jobs.

## 8. Needs the owner

1. Install the [Mend Renovate app](https://github.com/apps/renovate) on `gartcimore/kornogHosted` only, then merge `renovate.json`. The first run opens an onboarding issue and a Dependency Dashboard. Check that it lists `arr/docker-compose.override.yml`.
2. In the Proxmox UI check the last nightly vzdump of CT 123 (the agent cannot read it).
3. Pick the evening for the three steps, and say when Homarr's board or Home Assistant's morning brief must not be down.
4. Optional: the GitHub webhook to Discord (section 4). The URL is a secret.
5. Optional: apply the metrics role and the alert rules (`--tags imagemetrics`, then restart the Grafana container on the monitoring guest).

## 9. Migration from the parr checkout

Status: prepared, not applied. Branch `arr/vendor-parr`.

**What changes.** `arr/docker-compose.yml` is parr's `docker-compose.yml` at `f31e9d7` with the override merged in (traefik and socket-proxy removed, calibre `cpus: 3.0`, 11 image pins). Ansible copies it and `.env` to `/opt/parr`. The checkout and `docker-compose.override.yml` disappear from the guest. `arr/docker-compose.override.yml` is deleted from the repo. Nothing in the `parr` repo changes.

**What stays the same.**
- Directory `/opt/parr`, so `arr.service` (`WorkingDirectory=/opt/parr`) and the `stack_image_metrics` role need no change.
- Compose project name `parr`, now set in the file (`name: parr`), so the containers, the `parr_traefik` network and the `com.docker.compose.*` labels keep their identity and compose finds the existing containers instead of creating duplicates.
- Container names, networks, volumes, environment and labels. The compose file never used a bind mount relative to `/opt/parr` except `./traefik/dynamic` (traefik, removed). All data is under `DOCKER_CONFIG_DIR=/docker/appdata` and `DATA_DIR=/mnt/dataYmir`, outside `/opt/parr`.
- The old directory holds only the checkout, the untracked override and the git-ignored `.env` (also in `arr/.env` here, git-secret). Nothing else is local.

**Checked read-only on 2026-12-21.** `docker compose config` of the new file (env from `/opt/parr/.env`, values masked) is identical to parr's file plus the pins of the old override, except the project name (the check ran from a temp directory, where `name: parr` replaces the directory name). Against the override that is on the guest today (no pins) the only differences are the 11 image strings. `traefik` and `socket-proxy` are already absent from the live render because the override's `off` profile disables them, and no such containers run. The temp files were removed.

**Do it with step 1 of the catch-up** (section 5): that step restarts the whole stack anyway, and the pins recreate every container once, so the migration adds no extra downtime. Downtime is the same 2 to 4 minutes.

### Pre-checks

1. Proxmox: a fresh `vzdump` of CT 123 (Datacenter, Backup, Run now, or `vzdump 123 --mode snapshot --storage <storage>` on orisa). Check that it finished.
2. The app-level backups of section 5, point 3 (Sonarr, Radarr, Lidarr, Prowlarr, Bazarr). Nothing importing, no active torrents.
3. `git secret reveal` works on your machine and `arr/.env` is present.
4. Dry run on the branch, which changes nothing on the guest: `cd ansible && ansible-playbook site.yml --limit arr --tags stacks -e compose_stack_autostart=false --check --diff`. Expect: new `/opt/parr/docker-compose.yml` content only (the existing `.env` and unit unchanged). `--check` does not remove the checkout.

### Cutover

```bash
ssh gart@192.168.0.23 'sudo systemctl stop arr && sudo docker ps --format "{{.Names}}"'   # expect: only alloy
ssh gart@192.168.0.23 'sudo mv /opt/parr /opt/parr.git-f31e9d7'                            # keeps the checkout, .env and override for rollback
cd ansible
ansible-playbook site.yml --limit arr --tags stacks -e compose_stack_autostart=false       # creates /opt/parr, copies compose + .env, does not start
ssh gart@192.168.0.23 'cd /opt/parr && sudo docker compose pull'                           # only if the pins were not pulled before
ssh gart@192.168.0.23 'sudo systemctl start arr'
ssh gart@192.168.0.23 'cd /opt/parr && sudo docker compose ps && sudo docker compose ls'
```

The `--limit arr --tags stacks` run also touches the `alloy` stack, which is unchanged. Downtime is from the `stop` to gluetun healthy: 2 to 4 minutes, plus the image pull if it was not done earlier (add 1 to 3 minutes). The new images cannot be pulled earlier, because the new compose file is only on the guest after the playbook run.

### Verification

- `docker compose ls`: one project `parr`, status `running(11)`, config file `/opt/parr/docker-compose.yml` only.
- `docker ps -a`: the same 11 names as before (gluetun, qbittorrent, gluetun-qbt-watchdog, prowlarr, sonarr, radarr, lidarr, bazarr, seerr, homarr, calibre-web-automated) and no second set with a suffix. gluetun and homarr `healthy`.
- `docker network ls`: `parr_traefik` still there, no new `*_default` network.
- The checks of the verification table in section 5: Prowlarr to Sonarr, Radarr, Lidarr sync, Seerr, Homarr board, the Home Assistant `rest_command` returns HTTP 200, `systemctl status arr`, `arr-image-metrics` metric.

### Rollback

```bash
ssh gart@192.168.0.23 'sudo systemctl stop arr && sudo mv /opt/parr /opt/parr.vendored && sudo mv /opt/parr.git-f31e9d7 /opt/parr && sudo systemctl start arr'
```

That is the previous state (parr checkout, override without pins; the containers come back with the images that are cached locally, `:latest`). Revert the Ansible change on `main` too, or the next playbook run re-applies the new layout. If the data looks wrong, restore the vzdump or the app zips. Delete `/opt/parr.git-f31e9d7` only after a week of good running.
