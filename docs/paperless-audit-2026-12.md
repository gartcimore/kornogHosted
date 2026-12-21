# Paperless-ngx audit against best practices (2026-12-21)

Read-only audit of the `paperless` guest (CT 128) running Paperless-ngx 3.6.2. Nothing was changed: only `docker inspect`, `docker logs`, read-only Django ORM queries and file reads. No secret value was read or printed (key names only). Runbook: [paperless.md](paperless.md). Backup plan: [ymir-backup.md](ymir-backup.md).

Items marked **[OWNER]** need the owner (DSM, Gmail, a decision, or a live change on the guest).

## Top findings

1. **No portable export exists.** The `export/` folder is empty. The `paperless-to-drogo` job (Hyper Backup, DSM) copies files of `media/` only. Restoring needs the PostgreSQL dump and the media from the same day, and no restore has been tested.
2. **The archive is not human readable and metadata is thin.** Files on disk are `0000002.pdf` style (no `PAPERLESS_FILENAME_FORMAT`, no storage paths). 307 of 332 documents have no correspondent, 308 have no document type. No ASN is used.
3. **Authentication is password only.** Two superusers (`admin`, `gart`), no MFA on either, the default-named `admin` account is still active, and port 8000 is published on the guest network next to the Traefik route, which has no middleware.
4. **Mail ingestion works but leaves a trail.** 25 `consume_file` failures in 4 days: 15 are duplicates (expected with `DELETE_DUPLICATES`), 10 are `File not found` on the mail temp folder, all on 2026-12-18 17:37 (the `mail_fetcher` by-hand lesson in `paperless.md`). None since.
5. **Matching is mostly Auto.** 13 of 16 tags use Auto matching, which already mis-tagged an invoice as a pay slip once (fixed with a regex for `pay slip`). With 332 documents the classifier has little to learn from.

## Already good

- Image pinned to `3.6.2`, container healthy, Celery worker answers ping, 731 MB used of a 2 GB limit.
- Database over TLS with `sslmode=verify-full`, connection pool capped (`PAPERLESS_DB_POOLSIZE=8`), broker on a prefix-limited Valkey ACL.
- Secrets in git-secret, `PAPERLESS_SECRET_KEY`, `PAPERLESS_DBPASS`, `PAPERLESS_ADMIN_PASSWORD` set in `.env` (names only checked). The secret key is not the default.
- `ALLOWED_HOSTS` and `CSRF_TRUSTED_ORIGINS` are limited to `paperless.kornoglab.fr` (plus loopback for hosts), signups off, `DEBUG` off.
- Backup layers: nightly `pg_dump` of the `paperless` database (03:30, 14 daily and 6 monthly kept, on Ymir), Hyper Backup to the USB drive and to drogo (daily 05:00), documents on Ymir, not on the guest disk.
- Weekly sanity check scheduled and last run succeeded (2026-12-19 23:30 UTC). Classifier retrains hourly. No OCR failures.
- Mail rule moves processed mails to `paperless/done`, so nothing is imported twice. Mail is checked every 10 minutes.
- No unused tags, no unused correspondents. Free space: guest disk 9.1 GB of 16 GB free, Ymir share 5.3 TB free.

## 1. Ingestion

| Item | Current state (evidence) | Gap | Suggested fix (effort, risk) |
|---|---|---|---|
| Consume folder | `/usr/src/paperless/consume` bind-mounted from the Ymir share. Polling every 30 s (`PAPERLESS_CONSUMER_POLLING_INTERVAL`), `PAPERLESS_CONSUMER_RECURSIVE=true`, `DELETE_DUPLICATES=true` | Sub-folders as tags is off (`CONSUMER_SUBDIRS_AS_TAGS` false). Barcodes and ASN barcodes are off | Optional. Sub-folders as tags suits a scanner profile per topic (5 min, low). Skip if the scanner has one profile |
| Mail accounts | 1 account `gmail` (IMAP, SSL) | App password lives in the DB, rotation is manual | Note a rotation date in the runbook (5 min, none) **[OWNER]** |
| Mail rules | 1 rule `gmail label paperless`: folder `paperless`, attachments only, action **move** to `paperless/done`, max age 7300 days. 142 processed mails: 72 success, 70 processed without consumption | 70 without consumption is high (about half). Probably duplicates or mails without a usable attachment, not checked per mail | Review the list under Mail > Processed mails once (10 min, none) |
| Workflows | 1 workflow `partage famille`, enabled, trigger type document added, action assignment | None found | Keep. Add a second workflow only if the Inbox idea below is adopted |
| Inbox tag | **None** (`is_inbox_tag` on no tag). 0 documents carry it | New documents are not queued for review. Documents without correspondent: 307 | Create tag `inbox` with Inbox flag, assign it in the workflow (10 min, low) **[OWNER]** |

## 2. Organization

| Item | Current state | Gap | Suggested fix |
|---|---|---|---|
| Counts | 332 documents (24 in trash). 16 tags, 1 correspondent, 0 document types, 0 storage paths, 0 custom fields, 0 saved views | Correspondents, types and storage paths are not used | Add document types (facture, impots, bulletin de paie) and correspondents for the 5 biggest senders, then let the classifier learn (1 h, low) **[OWNER]** |
| Matching algorithms | Tags: 13 Auto, 1 Regex (`pay slip`), 1 Any, 1 None. The single correspondent: Auto | Auto on 13 tags with few examples gives false positives | Switch tags that have a stable keyword to Any or Regex, as done for `pay slip` (30 min, low, reversible) |
| Unused objects | No tag, correspondent or type with 0 documents | none | none |
| Biggest tags | travaux 134, impots 131, pay slip 110, facture 97, email 39, 2025 16, 2026 15 | Year tags (`2025`, `2026`) duplicate the document date | Replace by saved views filtered on the created date, then delete the tags (20 min, low) |
| On-disk names | Originals `0000002.pdf` style. `PAPERLESS_FILENAME_FORMAT` not set, 0 storage paths. `archive_filename` is null for 293 of 332 documents (OCR mode `auto` keeps the original when it already has text) | Not human readable without Paperless. Recovery from files alone is hard | Set `PAPERLESS_FILENAME_FORMAT={{ created_year }}/{{ correspondent }}/{{ created_date }} {{ title }}` or use storage paths. Paperless then renames every file (a long run on NFS, and it changes the files Hyper Backup tracks). Do it in one planned window after a fresh backup (1 h, medium) **[OWNER]** |
| ASN | 0 documents with `archive_serial_number` | Not used. Paper originals cannot be traced to a box | Only useful if paper is kept. Enable ASN barcodes, print labels, start at 1 (later, low) **[OWNER]** |

## 3. OCR

| Item | Current state | Gap | Fix |
|---|---|---|---|
| Languages | `PAPERLESS_OCR_LANGUAGE=fra+eng`, `PAPERLESS_OCR_LANGUAGES=fra` (installs French) | none | none |
| Mode, output | Mode `auto` (default, skips pages that already have text), output `pdfa` (default) | none | `pdfa` is the right choice for archives. Keep |
| Failures, last 30 days | Task history starts 2026-12-18 (guest is 3 days old). 0 OCR tasks failed. Log: 3 `tesseract Error during processing` and low DPI warnings, 1 "No text was found" fallback, all handled | none | Watch only |

## 4. Backups

| Item | Current state | Gap | Fix |
|---|---|---|---|
| The 05:00 job | A DSM **Hyper Backup** task `paperless-to-drogo` on Ymir, defined in DSM and not in this repo. Source `data/paperless` (media, consume, export), Smart Recycle, weekly integrity check, no encryption. Not a systemd timer or cron on the guest (no timer or cron mentions Paperless on the guest) | It copies files. It does not run `document_exporter` | Add a weekly `document_exporter` (see Now list) |
| Export with manifest | `export/` is **empty**. No `document_exporter` run has been scheduled. The runbook check 6 asks for one, there is no record it ran | A DB loss plus a media mismatch has no manifest to rebuild from | `docker exec -u paperless paperless document_exporter ../export --delta --no-progress-bar` weekly from a timer on the guest (30 min, low). Make a first one by hand **[OWNER]** |
| Landing and retention | drogo `192.168.0.44`, share `backup`, folder `ymir-paperless-to-drogo.hbk`. USB drive `ymir-usb` keeps 12 versions monthly. Last run time and size are only visible in DSM, **not read in this audit** | No freshness alert (also noted in `security-review-2026-12.md`) | Healthchecks ping from a Hyper Backup post-task script, or a monthly look at the task (30 min, low) **[OWNER]** |
| PostgreSQL | Yes. `paperless` is in the services list of `db`. `pg_dump --format=custom` nightly at 03:30 to the Ymir share, checked with `pg_restore --list`, 14 daily and 6 monthly kept. Included in Hyper Backup `ymir-usb` | 03:30 dump and 05:00 file copy are 90 minutes apart: a document consumed between them can exist in one and not the other | Acceptable. The exporter's manifest closes the gap |
| Restore tested | **No.** `paperless.md` says "Restore test: do one before trusting it". `ymir-backup.md` section 5 is unchecked | Untested backups | One restore drill: `pg_restore` into a scratch DB plus `document_importer` on a scratch guest (2 h, none to live) **[OWNER]** |
| Off-site | drogo `backup` share was not in the weekly S3 task (2026-12-18 note) | Not re-checked in this audit | Tick it in the S3 task in DSM **[OWNER]** |

## 5. Security

| Item | Current state | Gap | Fix |
|---|---|---|---|
| Users | `admin`: superuser, staff, active, last login 2026-12-18. `gart`: superuser, staff, active, last login 2026-12-19, 1 group. (`AnonymousUser` is the guardian placeholder) | Two superusers. Daily use through a superuser | Create a normal user for family and daily use, keep one superuser (15 min, low) **[OWNER]** |
| MFA | 0 authenticators for both users | No second factor on an app holding identity and tax documents | Enable TOTP for `gart` and `admin` in the user profile (5 min, low, keep recovery codes) **[OWNER]** |
| API tokens | 1 token (`gart`), 0 for `admin` | Token has no known owner or purpose note | Delete it if unused (2 min, low) **[OWNER]** |
| URL, hosts, CSRF | `PAPERLESS_URL=https://paperless.kornoglab.fr`. `ALLOWED_HOSTS` is that name plus loopback. CSRF origin is that name. Signups off | `SESSION_COOKIE_SECURE` reads false in settings | Check in a browser that cookies are `Secure` behind Traefik. Set `PAPERLESS_COOKIE_PREFIX` only if another app shares the domain (10 min, low) |
| Traefik route | `routes-paperless.yml`: Host rule, `websecure`, TLS, **no middleware** (no `lan-only`, no `lan-vpn`). Port 8000 is also published on `0.0.0.0` of the guest | Same pattern as finding 2 and 3 of `security-review-2026-12.md`. Safe while nothing is forwarded | Add the allow-list middleware when the entrypoint-wide one is done. Bind port 8000 to the Traefik source only through the guest firewall (planned item) |
| Secret key | `PAPERLESS_SECRET_KEY` set (name only). Value is not the built-in default | none | none |
| Admin password | `PAPERLESS_ADMIN_PASSWORD` still in `.env` | Only used at first creation, but kept in git-secret | Remove it from `.env` after the web change (5 min, low) |

## 6. Health

| Item | Current state | Gap | Fix |
|---|---|---|---|
| Documents | 332 (24 in trash), media 110 MB, data volume 44 MB | none | Trash is emptied by the scheduled task |
| Queue and workers | 0 pending or running tasks. Celery: 1 node online. Settings: web workers 1, task workers 1, 2 threads per worker (sized for 2 GB) | A batch upload queues behind one worker | Fine at this size |
| Disk | Guest `/` 9.1 GB free of 16 GB. Ymir share 5.3 TB free of 11 TB | none | none |
| Image tag | `paperless-ngx:3.6.2`, pinned. Renovate is active on the repo | none | none |
| Sanity checker | Scheduled task `sanity_check` last ran 2026-12-19 23:30 UTC, status success, no result text. Not run by hand: the scheduled run is enough and the audit stayed read-only | none | none |
| Logs, last 7 days | 14 `ERROR` lines in the container log: 10 `ConsumerError File not found` (mail temp file, 2026-12-18), 3 tesseract errors, 1 other. Warnings: 2 `Bad Request /api/documents/selection_data/`, 1 regex timeout, DPI notes | The regex timeout comes from a date-matching pattern on one document | Watch only |
| Unattended upgrades | `20auto-upgrades` present on the guest (fixed 2026-12-21 per the security review) | none | none |

Correction to the audit brief: task workers are **1** (not 8). The value 8 is `PAPERLESS_DB_POOLSIZE`.

## Prioritized fix list

### Now
1. **First `document_exporter` run, then weekly.** By hand once, then a systemd timer on the guest, into `export/`. Closes finding 1. **[OWNER]** runs the first one.
2. **Turn on TOTP** for `gart` and `admin`. **[OWNER]**
3. **Delete the unused API token** or note its purpose. **[OWNER]**
4. **Tick the drogo `backup` share in the S3 task** and read the last run time and size of `paperless-to-drogo` in DSM. **[OWNER]**

### Next
5. One restore drill (database plus importer on a scratch guest), then record it in `paperless.md`. **[OWNER]**
6. Daily user for family use, one superuser. Remove `PAPERLESS_ADMIN_PASSWORD` from `.env`. **[OWNER]**
7. Inbox tag plus workflow, correspondents and document types for the main senders, Any or Regex matching for stable tags.
8. Add the Traefik allow-list middleware and the guest firewall for port 8000 (shared with the hardening plan).
9. A freshness alert for the Hyper Backup task.

### Later
10. `PAPERLESS_FILENAME_FORMAT` or storage paths, in one planned window after a fresh backup. **[OWNER]**
11. ASN and barcode labels, only if paper originals are kept. **[OWNER]**
12. Replace year tags with saved views.
13. Gotenberg and Tika only if email bodies or office files are wanted (about 1 GB RAM, not available on this guest).

## Not checked

- Last run time and size of the Hyper Backup tasks (DSM only).
- Content of each of the 70 mails processed without consumption.
- Cookie flags in a real browser session.
- Whether the Valkey broker has `PAPERLESS_REDIS` TLS (known: none, LAN only).
