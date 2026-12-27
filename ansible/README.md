# Ansible: orisa (Proxmox) and its guests

Rebuilds the configuration described in [`docs/orisa-proxmox-setup.md`](../docs/orisa-proxmox-setup.md) from this repo. Run it from a workstation (pachimari) over SSH. Nothing is installed on the managed hosts except what the playbook installs.

## Layout

| Path | Purpose |
|---|---|
| `inventory/hosts.yml` | Hosts: `orisa` (group `proxmox`) and the LXC guests (group `guests`). Guests that run native services and no Docker are also in `native_guests` (today: `db`) |
| `group_vars/` | Shared settings: network, time zone, Proxmox host settings, NFS and backup definitions |
| `host_vars/<guest>.yml` | One file per guest: VMID, IP, size, mounts (`lxc:`) and compose stacks. This is the single place an IP is written for a guest |
| `site.yml` | Plays: host and guest creation on orisa, then software inside the guests (Docker on `guests:!native_guests`, native services on `native_guests`) |
| `roles/proxmox_host` | Packages, key-only SSH, NFS data mount, guest start ordering, vzdump tmpdir, backup storage and nightly job, web UI admin group/user/ACL |
| `roles/nut_client` | NUT client (`upsmon`) for the UniFi UPS 2U: shuts orisa down with the NAS units, Discord alerts with the battery level. Tag `nut`. Needs `nut/discord.env`. `SHUTDOWNCMD` is the wrapper `nut-shutdown`: a lost UPS contact shuts down only if the UPS was last seen on battery (guide 7b) |
| `roles/postfix_relay` | Postfix on orisa for email notifications: direct delivery on port 25 to an OVH redirection address (default mode `direct`, no secret), IPv4 only, bounces to a log-only sink so they never loop back to root, a Discord queue alert (timer), and optionally (`-e postfix_relay_manage_matchers=true`) the matchers `default-matcher` (Discord, everything) and `email` (all types, never `system-mail` or severity `unknown`). Optional fallback `postfix_relay_mode: relay` (authenticated SMTP, OVH or Gmail profile, login from `postfix/relay.env`). Off until `postfix_relay_enabled: true`. Tag `postfix`. Applied 2026-11-21 (guide section 7d) |
| `roles/disk_alert` | One timer on orisa (every 15 min) that posts to Discord when the host root filesystem, the LVM-thin pool (data or metadata) or the root filesystem of a guest (`pct exec <vmid> -- df`, every guest in the inventory) is 85% used or more. Repeats at most every 24 h, posts a recovery message. Reads `/etc/nut/discord.env` (installed by `nut_client`), never fails the unit. Tag `diskalert`. Guide section 7e |
| `roles/boot_alert` | Oneshot unit that posts "orisa started at ..., previous shutdown clean/not clean ..." to Discord at each boot. Reads `/etc/nut/discord.env`, never fails the boot. Tag `bootalert`. Guide section 7f |
| `roles/guest_admin` | On every guest: user `gart` with the keys root has, `sudo` (NOPASSWD), and in phase 2 an sshd drop-in (no root, no password login, `AllowUsers gart`) with `sshd -t` and visudo checks and a lockout guard. Switches in `group_vars/guests.yml`: `guest_connect_user` (root, then gart + sudo) and `guest_admin_lock_root`. Tag `access`. Guide section 7i (two-phase rollout, rollback) |
| `roles/lxc_guest` | Downloads the template, creates and starts each guest |
| `roles/postgres_server` | Native PostgreSQL 17 for the `db` guest: roles and databases per service, TLS with the wildcard certificate (kept fresh by a timer), `pg_hba` per client address, nightly dumps to Ymir with a failure alert, a Discord warning when the certificate has fewer than `postgres_server_cert_warn_days` (14) days left, guest time zone `postgres_server_timezone` (Europe/Paris). Tag `postgres`. Needs `postgres/db-passwords.env` and `nut/discord.env`. Applied 2026-11-18 (guide section 7c) |
| `roles/docker_host` | Time zone, Docker CE and compose plugin. With `docker_host_log_tag: true` in a guest's `host_vars` it also writes `/etc/docker/daemon.json` (log option `tag` = container name, for the Alloy log agent) and restarts Docker, which restarts every container of that guest. Off by default. See [`docs/monitoring.md`](../docs/monitoring.md) |
| `roles/valkey_server` | Native Valkey (Debian 13 package) for the `valkey` guest: bound to the LAN address, protected mode, default user off, one ACL user per service (`valkey_server_users`, key prefix, SHA-256 of the password from `valkey/users.env`), AOF, `maxmemory` 256 MB with `noeviction`. No TLS. Tag `valkey`. Runbook: [`docs/paperless.md`](../docs/paperless.md) |
| `roles/matrix_backup` | Nightly (03:45) Tuwunel online backup plus media copy to Ymir for the `matrix` guest, Discord alert on failure. Needs the `matrix` stack running and `nut/discord.env`. Tag `matrixbackup`. Runbook: [`docs/matrix.md`](../docs/matrix.md) |
| `roles/node_exporter` | `prometheus-node-exporter` (apt) on orisa and every guest, listening on the host's LAN address, port 9100. Scraped by Prometheus on `monitoring`. Tag `nodeexporter` |
| `roles/compose_stack` | Copies `rproxy/` (and other stacks) to `/opt/<name>` and runs `docker compose up -d`. A stack with `cert_watch` also gets a timer (daily) that restarts its container when the certificate files change (`rproxy`: Traefik). Tag `stacks` |
| `host_vars/zigbee.yml` | Guest `zigbee` (VMID 124): Zigbee2MQTT only, via `compose_stack` (stack with `dirs` and `files`, no `src`, because of `secret.yaml`; `force: false` keeps a migrated `configuration.yaml`). Created and deployed by `--limit orisa,zigbee`, see [`docs/zigbee2mqtt-migration.md`](../docs/zigbee2mqtt-migration.md) |
| `roles/stack_image_metrics` | Opt-in (`--tags imagemetrics`, never part of a normal run). Daily read-only node_exporter textfile metrics: image age and "changed but not applied" per container of one compose project. Today: `arr`. See `docs/arr-updates.md` |
| `roles/llm_stack` | Local LLM on the desktop `pachimari` (group `gaming`, local connection, opt-in: `--limit pachimari --tags llm -K`): Ollama (Qwen3 8B, default) and optionally llama.cpp (Inkling-2-Mini) behind one Open WebUI, run by rootful Podman as Quadlet units with the GPU through CDI. `llm-switch on/off/status` starts and stops it (KDE launchers "AI chat: start/stop"), nothing runs at boot. Images pinned with digests, tracked by Renovate. Checks the NVIDIA driver, Podman and `nvidia-ctk`, does not install them. Guide: [`docs/llm-setup.md`](../docs/llm-setup.md) |
| `roles/ymir_stack` | Deploys compose stacks to Ymir (Synology DSM) over plain SSH from the controller. Group `nas`, host `ymir`, tag `ymir` (never part of a normal run). Today: `acme`, `music-assistant`, `ledfx`. See "Stacks on Ymir" below |

## Set up the controller (once)

```bash
uv tool install --python 3.13 ansible-core ansible-lint   # Bazzite: no system install needed
cd ansible
ansible-galaxy collection install -r requirements.yml
```

## Usage

Always look first. A dry run changes nothing and shows what would change:

```bash
ansible-playbook site.yml --check --diff -K
```

`-K` asks for the sudo password of `gart` on orisa (the inventory logs in as `gart` and uses `become`). Then apply:

```bash
ansible-playbook site.yml -K
```

Useful subsets: `--tags host`, `--tags nut`, `--tags postfix`, `--tags diskalert`, `--tags bootalert`, `--tags mounts` (NAS mounts, `nas-wait`, guest start gate; role `proxmox_host`, guide 9.3), `--tags lxc`, `--tags docker`, `--tags stacks`, and `--limit rproxy` for one guest.

On an already-built host the dry run should show no changes on orisa. The first real run changes two cosmetic things on `rproxy`: the Docker apt source file is rewritten in the module's format, and apt refreshes.

## UPS monitoring and the Discord webhook (`nut/discord.env`)

The `nut_client` role needs the Discord webhook URL, which is a secret. It lives in `nut/discord.env` at the repo root (one line, `DISCORD_WEBHOOK_URL=...`, template in `nut/discord.env.sample`). The plain file is gitignored, like `arr/.env`: create it, then `git secret add nut/discord.env` and `git secret hide`, and commit the `.secret` file. `git secret reveal` restores it on a new checkout. The role stops with an error if the file is missing or has no URL, instead of installing a setup without alerts. The file is installed on orisa as `/etc/nut/discord.env` (0640, `root:nut`). Task output never shows it. Steps to apply and check: `docs/orisa-proxmox-setup.md`, section 7b.

## PostgreSQL passwords (`postgres/db-passwords.env`)
The `postgres_server` role reads one password per service from `postgres/db-passwords.env` on the controller (lines `PG_PASSWORD_<NAME>=...`). Create it with `postgres/make-secrets.sh [service ...]` (random, 64 alphanumeric characters, mode 600, never displayed, existing keys are kept). The plain file is gitignored: `git secret add postgres/db-passwords.env && git secret hide`, commit the `.secret` file. `postgres/copy-password.sh <service>` puts one password in the clipboard without showing it. The role stops with a message if the file or a service's key is missing. Guide: `docs/orisa-proxmox-setup.md`, section 7c.
## Paperless secrets (`paperless/.env`, `valkey/users.env`, `postgres/db-passwords.env`)
`paperless/make-secrets.sh` creates everything Paperless needs in one run and prints no secret: the database password (added to `postgres/db-passwords.env`), the Valkey ACL password (`valkey/users.env`) and `paperless/.env` (secret key, admin password, database password, broker URL). Run `git secret reveal` first so the existing database passwords are kept. Then `git secret add paperless/.env valkey/users.env postgres/db-passwords.env && git secret hide` and commit the `.secret` files. Runbook: [`docs/paperless.md`](../docs/paperless.md).

## Monitoring secrets (`monitoring/.env`, `monitoring/pve.env`)
The `monitoring` guest needs the Grafana admin password and secret key, the Discord webhook URL, and the Proxmox read-only API token for `pve-exporter`. `monitoring/make-secrets.sh` creates both files (mode 600, random values, nothing printed, the webhook is copied from `nut/discord.env`, the token value is asked for with hidden input, existing keys are kept). The plain files are gitignored: `git secret add monitoring/.env monitoring/pve.env && git secret hide`, commit the `.secret` files. Both are installed on the guest with mode 0600, and the playbook stops if one is missing. Runbook: [`docs/monitoring.md`](../docs/monitoring.md).
## Mail relay login (`postfix/relay.env`, optional relay mode only)
The default mode `direct` of `postfix_relay` needs no secret. Only the optional fallback `postfix_relay_mode: relay` reads `postfix/relay.env` on the controller (lines `RELAY_USER=<full mailbox address>` and `RELAY_PASSWORD=...`, template `postfix/relay.env.sample`). Create it with `postfix/set-relay-secret.sh`: it asks for both values without echo, writes the file with mode 600 and prints the git-secret commands. The plain file is gitignored: `git secret add postfix/relay.env && git secret hide`, commit the `.secret` file. In relay mode a real run stops with a message if the file is missing or incomplete; a dry run prints a warning, skips the SASL and sender files, and shows the other changes. On orisa the login is in `/etc/postfix/sasl_passwd` and its `.db` (`root:root 0600`). Task output never shows it. Guide: `docs/orisa-proxmox-setup.md`, section 7d.
## Stacks on Ymir (`--tags ymir`)

The `ymir_stack` role replaces copying files by hand and creating a project in Container Manager. For each entry of `ymir_stack_stacks` in `host_vars/ymir.yml` it creates `/volume1/docker/<name>`, copies the compose file and helper files, renders `.env` from the `env` mapping, copies the secret files with mode 0600, and runs `docker compose up -d` (with `--force-recreate` when any file changed, since compose does not notice changes in bind-mounted files such as `entrypoint.sh`).

It is opt-in (tag `never` on the play): a normal `site.yml` run does not touch Ymir.

**How it works, and the trade-off.** The play uses a local connection. Every remote step is one `ssh` call from the controller (checksum with `sha256sum`, `cat > file.new && chmod && mv`, `docker compose`), so DSM needs no Python and no Ansible module. Ansible's own `copy`, `file` and `docker_compose_v2` modules need Python on the target, which DSM does not reliably have and which a DSM update can remove. The cost: no module diff output and no `--diff` of file contents; change detection is a SHA-256 comparison. `--check` is supported: it reads checksums (read-only ssh calls), prints which files would be copied, and creates and starts nothing. A first dry run on a new stack reports every file as different because the directory does not exist yet.

Settings (defaults in `roles/ymir_stack/defaults/main.yml`): `ymir_stack_ssh_user` / `ymir_stack_ssh_host`, `ymir_stack_root` (`/volume1/docker`), `ymir_stack_docker` (`/usr/local/bin/docker`), `ymir_stack_compose` (`<docker> compose`; set to `/usr/local/bin/docker-compose` if DSM has no compose plugin), `ymir_stack_sudo` (`sudo -n`; set `""` when the user is in the `docker` group), `ymir_stack_autostart` (false: copy only).

Requirements on Ymir: SSH enabled (Control Panel > Terminal & SNMP), the key of the controller in `~/.ssh/authorized_keys` of the user, and that user allowed to run docker. On DSM, `sudo` asks for a password, so use the `docker` group: `sudo synogroup --add docker <user>` (log in again afterwards). The group alone is not enough, because DSM 7 creates `/var/run/docker.sock` as `root:root`. Fix it with `sudo chown root:docker /var/run/docker.sock`, and keep it across reboots with a DSM Task Scheduler task (triggered task, user root, event Boot-up, script `sleep 30; chown root:docker /var/run/docker.sock`). Then `docker ps` works without sudo and `ymir_stack_sudo: ""` is set in `host_vars/ymir.yml`.

### Secret files (`acme/acme.secrets.env`)

Same convention as `arr/.env` and `nut/discord.env`: the plain file is gitignored (`acme/.gitignore`) and only `acme/acme.secrets.env.secret` is committed. One-time step for the owner, from the repo root:

```bash
git secret add acme/acme.secrets.env
git secret hide
git add .gitsecret/paths/mapping.cfg acme/acme.secrets.env.secret
git commit -m "acme: add the encrypted secrets file"
```

On a new checkout, `git secret reveal` restores the plain file. The role stops with a message if it is missing. Fill the file from `acme/acme.secrets.env.sample` first (OVH keys and the DSM administrator login, upper-case `SYNO_*` names).

### Deploy and redeploy acme

```bash
cd ansible
ansible-playbook site.yml --limit nas --tags ymir --check   # look first
ansible-playbook site.yml --limit nas --tags ymir           # deploy / redeploy
```

Change `acme/` or `host_vars/ymir.yml`, run the same command again. Then `docker logs acme-kornoglab` on Ymir (or Container Manager > Container > Log) and look for the `OK:` / `WARNING:` certificate line. Details of the DSM deploy: [`acme/README.md`](../acme/README.md). Adding a stack: add an entry with `name`, `src`, `files`, `env`, `secret_files`.

## Adding a guest

1. Pick an address and VMID (convention: VMID is `1` + last octet) and record it in `docs/ip-inventory.md`.
2. Add the host under `guests:` in `inventory/hosts.yml`.
3. Create `host_vars/<name>.yml` from `host_vars/rproxy.yml`.
4. `ansible-playbook site.yml -K --limit orisa,<name>`. One run is enough: `lxc_guest` creates only the guests named in `--limit` (and never one whose `lxc.create` is `false`), and the access play falls back to root when the admin login is refused, creates `gart`, then switches back to `gart` for the later plays.
5. A guest with native services and no Docker (like `db`): also add it under `native_guests:` in the inventory and give it its own play or role in `site.yml`. Docker and compose stacks run only on `guests:!native_guests`.

## Limits (read before relying on it)

- **Guests are configured only when created.** If `host_vars/<guest>.yml` changes later (memory, mounts), the existing guest is not modified. Change it with `pct set`, then update the file to match. A drift check is not implemented.
- **Rebuilding the host from scratch has not been tested.** The dry run against the live hosts is the evidence that it matches. A real rebuild is.
- **The empty mount point is made immutable only while the share is not mounted** (it cannot be changed underneath a mount). On a fresh host the role does this before the first mount.
- **The playbook never touches permissions on the NFS share root.**
- **Not managed** (by design, they hold secrets or are done in a UI): the Let's Encrypt certificate and OVH credentials (Datacenter > ACME), the Discord notification target and its token (only the two matchers and root@pam's email are managed, by `postfix_relay` on request), two-factor authentication, the network bridge and the future LACP bond (see section 4b of the guide, applied at the console), the BIOS settings, and anything on UniFi or DSM (DNS records, fixed IPs, NFS rules). These are documented in the guide.
- **Untested paths:** guest creation (`pct create`), template download, `pvesm add`, and creation of the backup job and users run only when something is missing, so the dry run on the live host skips them. The `pct`/`pvesh`/`pveum` parameter names were checked against the live CLI, but the creation commands themselves have not been executed.
- Ansible on the host runs as root. Keep decrypted secrets out of this tree.
