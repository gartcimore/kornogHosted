# Paperless-ngx and the shared Valkey guest: runbook

Paperless-ngx on the `paperless` guest (CT 128, `192.168.0.28`) and a shared Valkey broker on the `valkey` guest (CT 129, `192.168.0.29`). Plan and decisions: [auth-monitoring-paperless-plan.md](auth-monitoring-paperless-plan.md), Part 3. **Status: written and checked offline (2026-12-18). Nothing is applied to the guests yet.** Steps marked [OWNER] are done by you.

## What is built

| Part | Where | What it does |
|---|---|---|
| Guest `valkey` | `ansible/host_vars/valkey.yml` | LXC 129, 1 core, 512 MB, 4 GB disk, start order 2. Native Debian 13 package `valkey-server` 8.1 (no Docker, group `native_guests`, excluded from the PostgreSQL play) |
| Role `valkey_server` | `ansible/roles/valkey_server` | Bind to `192.168.0.29` and loopback, protected mode, `default` user off, one ACL user `paperless` limited to keys `paperless:*`, AOF on, `maxmemory 256mb`, `noeviction`. Only the SHA-256 of each password is on the guest. Tag `valkey` |
| Guest `paperless` | `ansible/host_vars/paperless.yml` | LXC 128, 2 cores (ceiling), 2 GB RAM, 512 MB swap, 16 GB disk, start order 3. Docker host. `/mnt/dataYmir/paperless` of orisa is bind-mounted at `/mnt/paperless` with the idmap of `arr` (guest 1000 is host 1000) |
| Stack `paperless` | `paperless/` | One container, `paperless-ngx:3.6.2`. No Gotenberg, no Tika, no broker container, email import off. Search index and classifier in a Docker volume on the guest disk |
| Stack `alloy` | `alloy/` | Log agent, as on the other Docker guests (`docker_host_log_tag: true`) |
| DB role | `ansible/host_vars/db.yml` | `paperless` role and database on `db`, client `192.168.0.28`, TLS only |
| Route | `rproxy/traefik/dynamic/routes-paperless.yml` | `paperless.kornoglab.fr` to `192.168.0.28:8000`, own login, no forward-auth |
| Metrics | `monitoring/prometheus/prometheus.yml` | node metrics of `paperless` and `valkey` |
| Secrets script | `paperless/make-secrets.sh` | One run creates every secret below without printing any |

Done by hand on 2026-12-18 (not in Ansible): UniFi A records `paperless.kornoglab.fr` to `192.168.0.21` (Traefik) and `valkey.kornoglab.fr` to `192.168.0.29`; folders `/volume1/data/paperless/{media,consume,export}` on Ymir (mode 777, owner `gart` 1026, like the other folders of that share).

## Configuration choices

- `PAPERLESS_URL=https://paperless.kornoglab.fr`, `PAPERLESS_TIME_ZONE=Europe/Paris`, OCR `fra+eng` (`PAPERLESS_OCR_LANGUAGES=fra` installs French, English is in the image). Admin user `admin`.
- Database: `PAPERLESS_DBHOST=db.kornoglab.fr` and `PAPERLESS_DB_OPTIONS=sslmode=verify-full,sslrootcert=system`. `PAPERLESS_DBSSLMODE` was removed in Paperless 3. `verify-full` works because the `db` certificate is the Let's Encrypt wildcard, which the container's system trust store knows, and `db.kornoglab.fr` is in it. If the connection fails on the certificate, fall back to `sslmode=require` (encrypted, not verified) and note it here.
- Broker: `PAPERLESS_REDIS=redis://paperless:<password>@valkey.kornoglab.fr:6379` with `PAPERLESS_REDIS_PREFIX=paperless:`. Paperless prefixes its Celery, channel and cache keys with it, which is what the ACL `~paperless:*` relies on. **No TLS** on Valkey for now (LAN only, as decided): the password crosses the LAN in clear text. Add TLS and `rediss://` with the hardening plan.
- If tasks fail with a `NOPERM` error in Paperless's log, the ACL is too tight: widen `valkey_server_acl_commands` in `ansible/roles/valkey_server/defaults/main.yml`, or check `ACL LOG` on the guest.
- The consume folder is on NFS and filled over SMB, so inotify does not see new files: `PAPERLESS_CONSUMER_POLLING_INTERVAL=30` and `PAPERLESS_CONSUMER_RECURSIVE=true` (sub-folders work).
- RAM: 1 web worker, 1 task worker, 2 threads. Raise them only after measuring in Grafana.
- Paperless's own cache (local) is on the guest. Documents (`media`), `consume` and `export` are on Ymir.

## Apply order

All commands from `ansible/` in your clone, on the branch with the secrets committed.

1. [OWNER] Secrets (needs the YubiKey). One script, then one encrypt step:
   ```bash
   git checkout feat/paperless          # or after the merge, main
   git secret reveal
   paperless/make-secrets.sh
   git secret add paperless/.env valkey/users.env postgres/db-passwords.env
   git secret hide
   git add .gitsecret/paths/mapping.cfg paperless/.env.secret valkey/users.env.secret postgres/db-passwords.env.secret
   git commit -m "paperless: secrets"
   ```
   The script keeps existing values, so it is safe to run again. `postgres/db-passwords.env` must have been revealed first, the script refuses otherwise. Keep the revealed plain files in place for the playbook (they are git-ignored).
2. [OWNER] Database role (`db` exists, `nut/discord.env` must be revealed as for any `--tags postgres` run):
   ```bash
   ansible-playbook site.yml --limit db --tags postgres --check --diff
   ansible-playbook site.yml --limit db --tags postgres
   ```
3. [OWNER] Create both guests, set them up, install Valkey, deploy Docker and the stacks (`-K` is orisa's sudo password):
   ```bash
   ansible-playbook site.yml -K --limit orisa,valkey,paperless --check
   ansible-playbook site.yml -K --limit orisa,valkey,paperless
   ```
   To create the guests without starting Paperless yet, add `-e compose_stack_autostart=false`. `--limit orisa,<name>` creates only the guests named in the limit. The run also installs node-exporter and Alloy on the new guests.
4. Route and metrics:
   ```bash
   ansible-playbook site.yml --limit rproxy --tags stacks        # routes-paperless.yml
   ansible-playbook site.yml --limit monitoring --tags stacks    # Prometheus scrapes .28 and .29
   ```
5. [OWNER] Backups in DSM, see [ymir-backup.md](ymir-backup.md) (tick `data/paperless` in `ymir-usb`, daily task to drogo).
6. [OWNER] The scanner or phone app. Point it at the SMB path of the consume folder: `\\ymir\data\paperless\consume` (share `data`, folder `paperless/consume`), with a DSM user that can write there. Check the share name and the user in DSM. Folders are mode 777 like their neighbours, so the Paperless container (uid 1000) can read and delete what the scanner drops. To tighten later: as root on Ymir, `chown -R 1000:1000 /volume1/data/paperless` and `chmod -R 770`, and give the scanner's DSM user write access through a DSM permission.

**First start: media folders must be owned by uid 1000.** Paperless's init runs as root and creates `media/documents/*` as the guest's root, which is host uid 100000 on Ymir (no squash). `chown` to 1000 then fails over NFS, and the app (uid 1000) cannot write (`Permission denied` on import). Fixed on 2026-12-18 by creating the folders as uid 1000 before Paperless first touches them, on the `paperless` guest:
```bash
sudo setpriv --reuid 1000 --regid 1000 --clear-groups mkdir -p /mnt/paperless/media/documents/{originals,thumbnails,archive}
```
If a root-owned folder already exists, remove it first (`sudo rm -r`, guest root owns it), then run the command above and restart the stack. The `chown ... Operation not permitted` lines in the container log are harmless once the folders are owned by 1000.

Log in as `admin`. The password is `PAPERLESS_ADMIN_PASSWORD` in `paperless/.env`; it is only used when the admin user is first created. Change it in the web page, then it no longer matters in the file.

## Checks

1. Valkey, on the guest: `systemctl status valkey-server`, `ss -ltn | grep 6379` shows `192.168.0.29` and `127.0.0.1`. Without a login, `valkey-cli -h 192.168.0.29 ping` answers `NOAUTH` or an error, and `valkey-cli --user paperless --pass '<pw>' -h 192.168.0.29 ping` answers `PONG`. A key outside the prefix is refused: `set other 1` gives `NOPERM`.
2. `systemctl status paperless` and `docker logs paperless` on `paperless`: migrations ran, no database or Redis error.
3. `https://paperless.kornoglab.fr` loads with a valid certificate, `admin` can log in.
4. Drop a scanned PDF in `consume/` (over SMB): within about 30 seconds it is consumed, OCRed (French text found by search) and the source file is gone.
5. Files in `media/` on Ymir (`ls -ln /volume1/data/paperless/media`) and from the guest (`ls -ln /mnt/paperless/media`) show the expected owner.
6. Export: `docker exec paperless document_exporter ../export`, check `/volume1/data/paperless/export`.
7. Grafana, dashboard Nodes: `paperless` and `valkey` appear. Docker logs dashboard: `paperless` container logs appear.
8. Valkey down: uploads wait and run when it is back. Stop it for a minute and confirm.

## Restore

- **Paperless guest lost:** `ansible-playbook site.yml -K --limit orisa,paperless` rebuilds it (documents are on Ymir). The search index is rebuilt with `docker exec paperless document_index reindex`. vzdump skips the bind mount, so the guest backup holds only the local volume.
- **Database lost or damaged:** restore the `paperless` database from the nightly dump on `db` (`/mnt/pgbackup/<date>/`, see [orisa-proxmox-setup.md](orisa-proxmox-setup.md) section 7c, "Restore"). Documents in `media/` and the database must match: restore both from the same day when possible.
- **Documents lost on Ymir:** restore `data/paperless` from the daily Hyper Backup task (drogo) or the `ymir-usb` drive, [ymir-backup.md](ymir-backup.md) section 6.1. A second route is the `document_importer` on an empty install from the `export/` folder.
- **Valkey lost:** rebuild with `--limit orisa,valkey`. The queue is lost, documents are not. Uploads in flight must be repeated.
- Restore test: do one before trusting it, as for `rproxy` and `db`.

## Not verified yet

- Whole stack: nothing has run. Ansible `--syntax-check` passes and the ACL, config and secrets script were rendered locally only.
- Paperless 3.x variable names were read from the v3.6.2 docs. `verify-full` with `sslrootcert=system` and the ACL command set are the likeliest things to need a tweak at first start.
- Valkey's systemd unit uses `PrivateUsers=true`; if it fails to start inside the unprivileged LXC, add a drop-in with `PrivateUsers=false`.
- The DSM permissions of the consume folder over SMB.
- `max_connections` on `db` is 50, shared with Authelia: watch it with a pool of a few connections.

## Email import from Gmail (set up 2026-12-18)

Attachments only (PDF, images): Gotenberg and Tika are not installed, so email bodies are not imported.

- **Account** (Paperless > Mail > Mail accounts, entered by the owner): `gmail`, `imap.gmail.com:993` SSL, username the Gmail address, password a Google **app password** named `paperless` (Google account > Security > App passwords, needs 2-step verification). The password lives in the Paperless database on `db`, not in the repo. Revoke it in the Google account to cut access.
- **Gmail labels**: `paperless` (to import) and `paperless/done` (created as `done` nested under `paperless`). Gmail exposes labels as IMAP folders; IMAP is always on.
- **Rule** `gmail label paperless` (created with `manage.py shell`): folder `paperless`, maximum age 7300 days (20 years: only mails the owner labels are read, so old ones are welcome), attachments only, title from the subject, tag `email`, then **move** the mail to `paperless/done` so it is never imported twice.
- **Use**: put the `paperless` label on a mail with a PDF attached, by hand or with a Gmail filter (bank, energy supplier...). Paperless checks every 10 minutes (`PAPERLESS_EMAIL_TASK_CRON`).
- **Logs**: `docker exec paperless tail /usr/src/paperless/data/log/mail.log` on the `paperless` guest. Processed mails are listed under Mail > Processed mails.
- To also archive email bodies: add the Gotenberg and Tika containers (about 1 GB RAM) and change the rule's consumption scope.

## Running manage.py by hand (lesson, 2026-12-19)

- Always run as the `paperless` user: `docker exec -i -u paperless paperless python3 manage.py ...`. As root, files Paperless writes later (for example `data/log/mail.log`) end up owned by root, the worker can no longer write them, and `celery.log` fills with logging errors. Root also has no access to `media/` on Ymir (NFS), so document file moves fail.
- Never run `mail_fetcher` with `docker exec`: the attachments go to a temporary folder that disappears with the process, and every import fails. Let the 10-minute schedule run.
- Tag `pay slip` matches by regex `bulletin\s+de\s+(paie|salaire)|payslip|fiche\s+de\s+paie` (case-insensitive), set 2026-12-19 after the automatic matcher tagged an invoice. Checked against all 18 payslips, no false positive.
