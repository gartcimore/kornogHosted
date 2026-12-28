# Ymir backup plan and restore runbook

Ymir (`192.168.0.54`, Synology NAS) holds the only copy of the irreplaceable data of the lab. This document describes how that data is copied to an external USB drive, how to restore it, and what is not covered. **Status: applied in part (2026-12-18): the USB drive and the `ymir-usb` task are in use. The restore test, host-config tar and freshness alert are still to do, see the checklist below.** Steps marked [OWNER] are actions on DSM, Ymir or the lab that only the owner runs.

Decision (owner): back up to an external USB drive that is plugged into Ymir from time to time and kept physically apart from the rack (Ymir and orisa). Media and downloads are not backed up, because they can be fetched again.

Related: [orisa-proxmox-setup.md](orisa-proxmox-setup.md) (section 6 storage and backups, 7c PostgreSQL dumps), [zigbee2mqtt-migration.md](zigbee2mqtt-migration.md), [`../ansible/README.md`](../ansible/README.md).

Status legend: [x] done, [ ] to do.

- [x] Drive bought, formatted and initialised in DSM (2026-12-18, shared folder `usbshare1`)
- [x] Hyper Backup task `ymir-usb` created and first backup done (2026-12-18 12:10, 239.92 GB, sources `data` subfolders `containers`, `parr_backup`, `postgres_backup`, plus `homes` and `proxmox-backup`; no encryption, no schedule, `docker` left out)
- [x] Run 2026-12-28: started 11:45, success 12:40 (55 min). About 205 GB written to the drive (node-exporter `usb1` counter; DSM shows no size once the drive is ejected). Sources `data`, `drogo-backup`, `homes`, `proxmox-backup`. Integrity check not run
- [ ] First restore test done (section 5)
- [ ] Host config tar on Ymir (section 1.3)
- [ ] Freshness alert (section 4.3)
- [ ] Second recipient for git-secret and Home Assistant backup location settled (section 1.4)

## 1. What is backed up

### 1.1 In

Sizes are `du` of the `data` share and of the `proxmox-backup` share on Ymir, as reported by the owner (2026-12-03).

| Path on Ymir | Why | Size | How it is made |
|---|---|---|---|
| `data/parr_backup` | Last snapshot of the old `parr` stack, see 1.6 | 3.5 GB | `parr/backup.sh` or by hand (unknown which) |
| `data/containers` | Docker volumes of the Ymir stacks: `acme-data` (ACME account key and issued certificate), `speedtest`, `core-keeper` (world), `librespeed`, and `zigbee2mqtt` (kept as a rollback copy until the Ymir container is retired) | 694 MB | live files of running containers. Copied while the containers run, which is fine for these small, mostly idle data sets. SQLite files (`speedtest`) could be copied mid-write: accepted, see the shortcut below |
| `data/postgres_backup` | Nightly `pg_dump` of the `db` guest (`globals.sql` and one `.dump` per database) | 168 KB | `postgres-backup.timer` in the `db` guest, 03:30 Paris. The folder is uid 100000, mode 0700, so Hyper Backup must run as the DSM system account (it does) |
| `proxmox-backup` (separate share) | vzdump archives of all orisa guests (rproxy, jellyfin, arr, db, zigbee). Holds the guest-local state that is in no repo: Jellyfin library and users, *arr and Homarr settings | about 85 GB live (retention 7 daily, 4 weekly, 3 monthly) | Proxmox job `nightly-ymir`, 02:00 |
| `data/paperless` (new, 2026-12-18) | Paperless documents (`media`), the `consume` folder and the `document_exporter` output (`export`). Irreplaceable: a scanned paper may be shredded. See [paperless.md](paperless.md) | grows with use | the `paperless` guest writes it. Ticked in the `ymir-usb` source list, and daily task `paperless-to-drogo` created (owner, 2026-12-18) |
| `data/host-config` (new, section 1.3) | Proxmox host config of orisa, tiny | under 10 MB | to be created |
| Home Assistant backups on Ymir (section 1.4) | Home Assistant already writes its automatic backups to the "Synology DSM: Ymir" location, keeping 5. The folder is set in the HA Synology DSM integration | unknown, see the owner step in 1.4 | Home Assistant automatic backup |
| `drogo-backup` (separate share) | Hyper Backup vault `drogo_homes.hbk` written by drogo (its home folders, nightly at 03:00). The only second copy of drogo's homes off drogo | 13 GB (2026-12-28) | Hyper Backup task on drogo. Ticked in the `ymir-usb` source list |
| `homes` (DSM user home folders, `/volume1/homes`) | Owner decision 2026-12-03: the home folders are backed up. Personal files of the DSM users | unknown, measure with `du -sh /volume1/homes` before the first run | DSM users. Include the whole share. Exclude the `@eaDir` and `#recycle` folders (DSM thumbnails and trash) |
| `/volume1/docker` (compose projects deployed by the `ymir_stack` role) | Compose files, `.env` and the rendered secret files of the Ymir stacks. Reproducible from the repo, but includes `acme.secrets.env` in plain form | small | Ansible `--tags ymir` |
| DSM configuration | Users, shared folders, NFS rules, UPS client, certificate import, Container Manager projects | about 1 MB | Hyper Backup option "Enable configuration backup" (section 2). Also export it by hand once (Control Panel > Update & Restore > Configuration Backup) after every DSM change |

Target payload: about 110 GB. Any drive of 500 GB or more works. The USB drive keeps several versions, so leave room for growth: the nightly vzdump files change names, and every deleted archive stays in the backup until its version is rotated out. A 1 TB drive is comfortable.

Shortcut: files of running containers are copied live, with no database dump. Fine for acme, speedtest and core-keeper. Upgrade (stop the container, or use the application's own export) if a real database ever lives in `containers`.

[OWNER] Paperless (added 2026-12-18), in DSM, nothing here is done by the repo:
1. [x] Hyper Backup > `ymir-usb` > Edit > Backup source: tick `data/paperless` (done 2026-12-18). The task ticks `data` subfolders one by one, a new folder is not picked up on its own.
2. [x] Daily copy to drogo (done 2026-12-18): Hyper Backup task `paperless-to-drogo` on Ymir, source `data/paperless`, destination drogo `192.168.0.44` share `backup`, directory `ymir-paperless-to-drogo.hbk`, daily 05:00, Smart Recycle, integrity check weekly on Sunday (DSM offers weekly only), transfer and client-side encryption off. Covers a dead NAS or a deleted file, not a fire. The drogo share `backup` is not in the weekly S3 task (`S3 1` holds hassio, homes, music, photo): tick it there for an off-site copy of the documents.
3. Restore of Paperless: [paperless.md](paperless.md), "Restore".

[OWNER] Other shares may exist on Ymir (DSM > Control Panel > Shared Folder). List them and add any that hold irreplaceable data (for example photos or documents) to the table before the first run. `homes` is already in the table.

### 1.2 Out, on purpose

| Path | Size | Why |
|---|---|---|
| `data/media` | 3.7 TB | Re-downloadable through Radarr, Sonarr, Lidarr and Bazarr. Losing it costs time, not data. The *arr databases (in the `arr` guest, hence in vzdump) remember what was there, so they can re-queue it |
| `data/downloads` | 1.1 TB | Transient by nature |
| `drogo` (second NAS), media shares (`data`, `downloads`, `video`, `music`) | - | Re-downloadable media, read by orisa. Not in the USB task |
| `drogo` shares `homes`, `photo` and `hassio` (owner, 2026-12-18) | - | Not media. drogo has two Hyper Backup tasks to Amazon S3: `Amazon S3 1` (`hassio`, `homes`, `music`, `photo`, bucket `drogobackup`, weekly Saturday 01:50, about 403 GB) and `Amazon S3 2` (`homes` only, bucket `home-folder-backup`, daily 23:40, 13 GB). **Decisions:** (1) `photo` on drogo is the main photo library (the photos cleaned on Ymir are the recent additions). A weekly S3 copy is enough, no daily needed. The Ymir USB task does not cover it. (2) `homes` moves to Ymir: Ymir's `homes` becomes the only one in use, and drogo's `homes` is copied into `homes/gart/from-drogo` on Ymir, then verified, before anything is deleted on drogo. After that `Amazon S3 2` is obsolete. (3) `hassio` (the `drogo_backup` location of Home Assistant) stays on drogo |

Residual risk accepted by the owner: a Ymir volume failure loses `media` and `downloads` until they are fetched again. Personal media (family photos or videos, home recordings) that are not re-downloadable must not sit in `media`. [OWNER] confirm that none does. If some does, add that folder to 1.1.

### 1.3 Proxmox host config (not backed up today, proposal)

`docs/orisa-proxmox-setup.md` section 6 says `/etc/pve` is in the cluster database and not in vzdump, and the checkbox "Host config backed up" is open. Today, losing the orisa disk loses the storage definitions, users, 2FA, the backup job, notification targets, the ACME account and the API token.

Simplest repo-managed fix: a small nightly systemd timer on orisa that writes one tar into a folder on Ymir. Ymir's USB task picks the folder up with the rest of `data`. Design only:

- **Where:** a task file in the existing `proxmox_host` role (tag `hostconfig`), or a small role `host_config_backup` next to `disk_alert`, using the same pattern (script, `.service`, `.timer`, `OnFailure=` Discord message through `/etc/nut/discord.env`).
- **What:** `/etc/pve` (readable through pmxcfs, includes `storage.cfg`, `user.cfg`, `jobs.cfg`, `priv/` with tokens), `/etc/network/interfaces`, `/etc/fstab`, `/etc/hosts`, `/etc/hostname`, `/etc/ssh/sshd_config.d/`, `/etc/vzdump.conf`, `/etc/subuid`, `/etc/subgid`, `/etc/nut/`, `/etc/postfix/`, `/etc/modules-load.d/`, `/root/.smb-drogo`, `/etc/systemd/system/` (hand-added units).
- **Where it lands:** `/mnt/dataYmir/host-config/orisa/orisa-<YYYY-MM-DD>.tar.zst`, owner root, mode 0600, folder 0700. NFS has no root squash, so root on orisa can write it.
- **Guard:** like `pg-backup`, write only if `/mnt/dataYmir` is a mount point and a sentinel file `.host-config-sentinel` exists, so a missing mount can never fill the root disk.
- **Retention:** keep the newest 14 files. The tar is a few hundred KB.
- **Secret handling:** the tar holds secrets (PVE tokens, SMB credentials, Discord webhook, root-only files). That is why it is mode 0600 and why the USB task is encrypted (section 2). Never copy it to the repo or to a cloud drive in clear text.
- **Alternative considered:** a vzdump host-config option. Proxmox VE has none (vzdump covers guests only; Proxmox Backup Server has a host backup client, but PBS is not installed). A tar is simpler.

Restore: install Proxmox (same version family), extract the tar to a scratch folder, and copy files back selectively (`storage.cfg`, `user.cfg`, `jobs.cfg`, network, fstab). Do not untar over `/etc/pve` while `pve-cluster` runs. Then run the Ansible playbook, which re-applies most of the same settings, and use the tar only to fill the gaps the README lists as unmanaged (certificate and OVH credential, notification target and token, 2FA, API token).

### 1.4 Irreplaceable and not on Ymir

| Item | Where it is | Risk | Fix |
|---|---|---|---|
| Home Assistant config, automations, Zigbee/Mosquitto settings, "Automatic backup" files | HA device `192.168.0.30`. Automatic backups (checked on the HA Settings > System > Backups page, 2026-12-03) go to: this system (keep 1), `drogo_backup` (additional storage), Home Assistant Cloud (latest backup only, 5 GB max) and Synology DSM: Ymir (keep 5). The DSM: drogo location is off. Encryption is turned off on every location | Ymir already receives the HA backups, so the USB backup will carry them once the right folder is included. Two points remain. The Ymir folder is set in the HA Synology DSM integration, and I do not know which share it is. And backups without encryption hold tokens and passwords in clear: acceptable on the encrypted USB drive, a risk on a NAS share and on the cloud copy. Zigbee pairing data is separate: z2m's data is in the `zigbee` guest (vzdump) | [OWNER] note the share and folder used by the DSM: Ymir location (HA Settings > Devices & services > Synology DSM, or Manage storage) and make sure it is inside the Hyper Backup source list. Optional: turn on backup encryption in HA and keep its key in the password manager (a lost key means unreadable backups) |
| GPG key for git-secret, on a YubiKey | pachimari plus the key | If the YubiKey is lost, every `.secret` file in the repo (arr, nut, postgres, zigbee, acme) is unreadable. The repo and GitHub only hold ciphertext | See "YubiKey recovery" below |
| Proxmox host config | orisa only | Section 1.3 | Section 1.3 |
| UniFi gateway, switch and DNS config, fixed IPs, LACP | UniFi console | The repo only has tables. Rebuilding by hand is long | [OWNER] download the UniFi backup file (Settings > System > Backups) after each change and keep it on Ymir in `data/host-config/unifi/` |
| `heimdall` `/docker/appdata` | Raspberry Pi, rollback copy until retired | Temporary | Not covered, delete when heimdall is retired |
| Password manager (if any), 2FA recovery codes | unknown | If the 2FA recovery codes live only on orisa or the NAS, they are lost with it | [OWNER] keep them off the lab |
| The git repo itself | pachimari and GitHub (`gartcimore/kornogHosted`) | Fine. GitHub is the off-site copy of the repo. External repo `gartcimore/parr` (pinned) is also on GitHub | none |

**YubiKey recovery.** Whether the private key was generated on the card or imported is not recorded. If it was generated on the card it cannot be exported. Two documented ways out, do the first:

1. **Second recipient (recommended).** The owner has spare YubiKeys configured and kept apart (2026-12-03). Check that each spare is a recipient of the repo: `git secret whoknows` lists the recipients and must show one entry per key. If a spare is not listed, add it with `git secret tell` and run `git secret hide`. Otherwise create a second GPG key pair on a different device (a second YubiKey kept in a drawer, or a software key whose private part is stored encrypted off-site). Add it with `git secret tell <email>` and run `git secret hide`, then commit. Every `.secret` file is now readable with either key. This is the same procedure as "Add a new team member" in the README.
2. **Revocation and rebuild.** Store a revocation certificate for the current key off-site (not in the repo). If the key is lost with no second recipient, revoke it, generate a new key and recreate each secret from its source: OVH token, Discord webhook, VPN credentials (`arr/.env`), PostgreSQL passwords (`postgres/make-secrets.sh`), Z2M MQTT login and network key (the network key is also in `coordinator_backup.json` inside the guest backup). It works, but costs an afternoon, and the Zigbee network key is only recoverable if the guest backup survives.

### 1.5 What the repo restores

| Layer | Restored from |
|---|---|
| orisa host settings, mounts, NUT, Postfix, alerts, backup job, guests (shape) | `ansible/` (`site.yml`), see [`../ansible/README.md`](../ansible/README.md) |
| rproxy, jellyfin, arr, db, zigbee software | `ansible/` with `--limit orisa,<guest>` |
| Ymir stacks (acme) | `ansible-playbook site.yml --limit nas --tags ymir` |
| Secrets | `git secret reveal` (needs the YubiKey or the second recipient) |
| Guest state (Jellyfin library, *arr and Homarr settings, z2m devices, Postgres data) | not in the repo: `proxmox-backup` (vzdump) and `postgres_backup` on Ymir, and therefore on the USB drive |
| DSM, UniFi, Home Assistant | not in the repo |

### 1.6 `parr_backup`

Inspected 2026-12-18: it held 12 full `tar.gz` snapshots of the old `parr` stack (2025-08-27 to 2026-10-21, 664 MB to 3.5 GB each, 21 GB in total) plus one unpacked copy. Nothing has written there since October: the `arr` guest's nightly vzdump now carries the live *arr state. Owner decision: keep only `parr_20261021_221648.tar.gz` (3.5 GB, last state of the old stack) and delete the rest. Done 2026-12-18. The deleted snapshots stay readable in the `ymir-usb` version of 2026-12-18 until it rotates out.

## 2. Tool choice and Hyper Backup settings

| | Hyper Backup to a USB share | restic or borg in a container on Ymir |
|---|---|---|
| Versions, dedup, client-side encryption | Yes (multi-version "Local Folder & USB") | Yes, better dedup |
| Includes DSM config | Yes, one checkbox | No |
| Restore | DSM UI, or Hyper Backup Explorer on a PC | CLI, needs the tool and the password |
| Lives in the repo | No (DSM state), documented here | Yes, compose file and script, reviewable |
| Moving parts | None to maintain, updated with DSM | One more container to deploy, update and monitor |
| Fit for "drive plugged in from time to time" | Needs the drive at run time. No plug-in trigger (see 2.2) | Same. A script could mount, run and unmount, but then it is a DIY mini product |

**Recommendation: Hyper Backup.** The owner wants nice, not over-done. It is already in DSM, it versions and encrypts, it restores the DSM config, and nothing new has to be deployed or updated. restic is the better tool for dedup and for being in git, but the data here is about 110 GB and mostly already-compressed archives, so dedup gains little, and the DSM configuration could not be saved by it at all. Cost of the choice: the task definition lives in DSM, not in the repo, which is why the settings below are written down here.

### 2.1 Settings, step by step

[OWNER] Do this in DSM after plugging in the drive. Labels follow DSM 7. They were **not** checked on the live DSM here, and Synology's help pages could not be read by the tooling used to write this plan. If a label differs, keep the intent.

1. Plug the drive into a USB 3 port of Ymir. Control Panel > External Devices: check that the drive shows up. If it is new, initialise it there (format ext4). An ext4 drive is read-only to Windows and macOS, which is acceptable: restores go through DSM or Hyper Backup Explorer.
2. Hyper Backup > `+` > **Data backup task**.
3. Destination type: **Local Folder & USB** (the multi-version one). Do **not** pick "Local Folder & USB (single-version)": Synology states that single-version tasks keep only one version and cannot be compressed or encrypted. The drive appears as a shared folder named `usbshare` (volumeUSB). Directory name: `ymir-backup`.
4. Select sources, in the tree tick: `data/parr_backup`, `data/containers`, `data/postgres_backup`, `data/host-config`, `data/ha-backup` (when it exists), the whole `proxmox-backup` share, and any other share from section 1.1. Leave `docker` unticked while the task is not encrypted (section 7). Leave `data/media` and `data/downloads` unticked. **Check on the first screen that subfolders can be ticked.** If DSM only allows whole shared folders, move the included folders into a new share `backup-src` (not done here, would need NFS and mount changes), or add the exclusions in the task settings. Do not start with the 4.8 TB `data` share ticked.
5. Application backup: none.
6. Task name `ymir-usb`. Tick **Enable configuration backup** (the DSM config). Leave **Enable backup schedule** unticked (see 2.2). Leave **client-side encryption off** (owner decision 2026-12-18: the archive must stay easy to open without Ymir, and there is no password to lose; consequences in section 7). Leave compression at the default.
7. Rotation: enable backup rotation, **From the earliest versions**, keep **12 versions** (one per monthly run, one year of history). Smart Recycle is the alternative if the owner runs it more often.
8. Integrity check: tick **Enable integrity check schedule**, **monthly**, at a time when the drive is normally plugged in (right after the backup, same evening). If the drive is away, the check fails, which is expected and the same as the missing-drive case in 4.3.
9. Notifications: Control Panel > Notification > Email, and Push Service or Webhooks. Enable Hyper Backup events (backup failed, integrity check failed). Synology community posts report that integrity check failures have no notification entry of their own in some DSM versions, only a log line. Verify this once and, if it holds, rely on the monthly manual look at the task status (4.1 step 4). Discord: DSM webhooks can post to a custom URL, a Discord webhook needs a JSON body with a `content` field. If that does not fit, use email (the OVH redirection already used by orisa).
10. Run **Back up now**. The first run copies about 110 GB, one to three hours over USB 3. The task shows the backup size afterwards. If it shows terabytes, the media folders were included: cancel and fix step 4.
11. After success: Control Panel > External Devices > **Eject**, wait for the confirmation, then unplug.

**Re-attach an ejected drive without unplugging it** (tested 2026-12-18 on Ymir). The task ejects the drive after a successful run. To use it again while it is still plugged in, find its USB port, then de-authorise and re-authorise that port. DSM detects the drive again within seconds:

```sh
ssh -t gart@192.168.0.54 'for d in /sys/bus/usb/devices/*/product; do echo "$(dirname $d | xargs basename): $(cat $d)"; done'   # drive showed as "2-1: Elements 25A2"
ssh -t gart@192.168.0.54 'echo 0 | sudo tee /sys/bus/usb/devices/2-1/authorized; sleep 2; echo 1 | sudo tee /sys/bus/usb/devices/2-1/authorized'
```

The port number can change if the drive is plugged into another port. Check that `/volumeUSB1/usbshare` is mounted afterwards.

### 2.2 Run when the drive is plugged in

Not found. No Synology documentation page for such an option could be read (the help site did not load for the tooling used). Synology's own forum has open requests for "start a backup when a USB drive is connected" and none is answered with a built-in option; a Hyper Backup task needs its destination present at the time it runs. Hyper Backup tasks are scheduled by time, or started by hand. USB Copy (a different DSM tool) has an auto-start on connect, but it makes plain copies without versions or encryption, so it is not used here.

Decision: no schedule on the task. The owner starts it by hand after plugging in ("Back up now"). The alert in 4.3 covers forgetting. A weekly schedule would raise a failed-task alarm each week the drive is away, and alarms the owner ignores are worse than none.

[ ] Verify in the live DSM whether the Hyper Backup version in use has a plug-in trigger. If yes, use it and drop the manual start.

## 3. Total loss of the data set (where each piece comes from)

The coverage matrix (the order for a rebuild is in section 6.4 and 6.5):

| Lost | Recover from |
|---|---|
| One file or folder on Ymir | USB drive (monthly) or, for guests and dumps, `proxmox-backup` and `postgres_backup` on Ymir itself (nightly) |
| One guest | `pct restore` from `ymir-backup` (see orisa guide section 6). Ymir does not need to be restored first |
| Ymir volume (disks) | New volume, DSM config, data from USB, then section 6 |
| orisa disk | Install Proxmox, host config tar, Ansible, guests from vzdump on Ymir |
| Ymir and orisa (fire, theft, power surge) | USB drive off-site: Ymir first, then orisa, section 6 |
| Drive only | Nothing lost, take the next copy. Keep a second drive to avoid a window with no copy |

Data written after the last USB run is lost in a total loss of Ymir: up to one backup interval of PostgreSQL dumps and `containers` changes. The vzdump files on Ymir die with it. This is the accepted cost of a manual routine.

## 4. The routine

### 4.1 Each run

1. Fetch the drive from its storage place. Plug it into Ymir. Wait until it appears in Control Panel > External Devices.
2. Hyper Backup > `ymir-usb` > **Back up now**. Wait until it ends (minutes after the first run; changed files only).
3. Open the task's version list and check: status success, a new version with today's date, size plausible (about 110 GB at first, growing slowly).
4. Optionally run the integrity check once a month: task menu > **Integrity check**.
5. Control Panel > External Devices > **Eject**. Wait for the confirmation. Take the drive away.
6. Write the date on the drive's log card or in your notes. If the alert in 4.3 is installed, the heartbeat does this.

### 4.2 Frequency

Monthly, and before risky changes (DSM update, disk replacement, large moves of data). Between runs, the nightly vzdump and Postgres dumps cover guest and database loss on Ymir itself. Every month is a trade-off: up to a month of changes to `containers` and DSM settings can be lost in a total loss.

### 4.3 What if the drive is not plugged in (alert design, not applied)

The aim is a message in the existing Discord channel when the last successful USB backup is older than 45 days. Hyper Backup cannot do that itself: its notifications fire on failures of a run, and there is no run when no drive is connected.

Design:

1. **Heartbeat on Ymir.** After a successful run, a file `data/host-config/.usb-backup-last` gets a fresh mtime. Two ways to produce it:
   - a DSM Task Scheduler job (root, daily) that reads the Hyper Backup log for the last "backup finished" line of task `ymir-usb` and touches the file only when that line is newer than the file. The log file and its line format must be read on the NAS first (`ls /var/log/synolog/` and a `grep` for `ymir-usb`, read-only), because they were not looked at;
   - or the plain manual fallback: the owner runs `touch /volume1/data/host-config/.usb-backup-last` over SSH as the last step of the routine. Works, but depends on remembering.
2. **Check on orisa.** A tiny role (tag `usbalert`, same pattern as `disk_alert`: script, service, daily timer, message through `/etc/nut/discord.env`) compares the mtime of `/mnt/dataYmir/host-config/.usb-backup-last` to now. Above 45 days, or missing, it posts a fixed text such as `orisa: last USB backup of ymir is N days old` (a number only, no secret in the message). The same unit would also warn when `/mnt/dataYmir` is not mounted, as the other alerts do.
3. **What it does not do:** it does not check that the data on the drive is good. The monthly integrity check and the restore test (section 5) do.

[OWNER] Decide: the DSM script (needs one look at the NAS log) or the manual `touch`. Recommendation: the script, falling back to `touch` if the log cannot be read reliably.

### 4.4 A second drive

When a second drive is bought, keep the same task design and rotate:

1. Create a second Hyper Backup task (`ymir-usb-b`) pointed at drive B, with the same sources and settings. A task is bound to one destination, so one task per drive.
2. Label the drives A and B. At each run, plug in the one that was away longest. Always keep one drive away from the rack, the other plugged in only during the run.
3. The first run on a new drive copies everything again (hours, not minutes).
4. The heartbeat (4.3) stays valid: it records the last success of either task, and an alert means both drives are stale.

## 5. Restore test

A backup that was never restored is a hope. Test after the first run, then **every three months**, and after any change of the Hyper Backup task or the password. Never restore over live data.

[OWNER] Procedure, with a postgres dump as the example (it has a checksum-able source):

1. Plug the drive in. Create a scratch folder `data/restore-test` on Ymir (or use a folder on pachimari, below).
2. Hyper Backup > `ymir-usb` > **Restore** (the restore icon on the task) > **Data** > choose the newest version > select only `data/postgres_backup` and `data/host-config`. Choose a destination folder that is **not** the original location: the scratch folder. If DSM only offers "original location", use Hyper Backup Explorer on pachimari (below) instead.
3. Verify. The restored dump folder is dated; compare it with the same dated folder still on Ymir:
   ```bash
   cd /volume1/data
   D=<YYYY-MM-DD>                       # a dump folder that exists in both places
   ( cd postgres_backup/$D && sudo sha256sum * ) > /tmp/live.sha
   ( cd restore-test/postgres_backup/$D && sudo sha256sum * ) > /tmp/restored.sha
   diff /tmp/live.sha /tmp/restored.sha && echo "OK: identical"
   ```
   (The dump folders are owned by uid 100000 with mode 0700, hence `sudo`.) A completed `<date>` folder is not written again, so the sums must match. Then check the dump is readable: `pg_restore --list <file>.dump | head` on the `db` guest, by copying the file through `/mnt/pgbackup`.
4. Second sample: restore one file of `containers` (for example `acme-data/ca/...`'s account file or `speedtest` SQLite) and compare its size and `sha256sum` to the live file (they can differ if the live one changed since the backup, then compare the mtime too).
5. Clean up: delete `restore-test` (`rm -rf` on a folder you created, after listing it). Eject the drive.
6. Record the date and result in `docs/orisa-proxmox-setup.md` next to the other restore tests, or in your notes.

**Restoring without Ymir, on pachimari.** Install Hyper Backup Explorer (a Synology desktop tool, Download Center), plug the drive in, open the `ymir-backup` folder from the drive (no password, the task is not encrypted). It lists the versions and extracts selected files to the local disk. Try it once while Ymir is healthy, so the total-loss path is known to work. Not verified here.

## 6. Restore runbook

### 6.1 One folder or file back on Ymir

Same as the test (section 5), but restore to the original location after checking the target is what you expect. For guest data prefer the guest backup (see the orisa guide section 6 and 7c) over the drive.

### 6.2 A guest back on orisa

From the Proxmox UI: node > `ymir-backup` > Backups > Restore, to a spare VMID, **without** "Start after restore" (the copy has the same static IP as the original), then swap. See the orisa guide section 6. For a lost guest that has state in no repo (Jellyfin, arr), this is the only path. For a guest without state (rproxy), `ansible-playbook site.yml -K --limit orisa,rproxy` is enough.

### 6.3 PostgreSQL

On `db`, see `docs/orisa-proxmox-setup.md` section 7c, "Restore". The dumps are in `/mnt/pgbackup/<date>/`.

### 6.4 Total loss of Ymir

Order matters. Everything else on the lab depends on Ymir: orisa mounts it, and vzdump writes to it.

1. **Hardware.** New NAS or new disks. Install DSM (same major version as before if possible). Create a volume. Set the fixed IP `192.168.0.54` (UniFi reservation, LACP on rack ports 11+12 if the bond is recreated, see [ip-inventory.md](ip-inventory.md)).
2. **DSM configuration.** Plug in the backup drive. Hyper Backup > Restore > the existing backup on the USB drive (relink), enter the password. Restore the **system configuration** first (shared folders, users, NFS rules, UPS client, certificate settings). If DSM refuses (different model or version), recreate by hand from the orisa guide section 9 and this document: shares `data`, `proxmox-backup`, `postgres_backup` (as a folder in `data`), NFS rules for `192.168.0.12` (and `.20`, `.23`, `.26` as the old list shows), `chmod 755 /volume1/data`.
3. **Data.** Restore `proxmox-backup`, `data/postgres_backup`, `data/containers`, `data/parr_backup`, `data/host-config`, `/volume1/docker` from the same task. Recreate the empty `data/media` and `data/downloads` folders. Recreate `.pgbackup-sentinel` in `postgres_backup` (`install -o 100000 -g 100000 -m 0600 /dev/null .pgbackup-sentinel`).
4. **Mounts on orisa.** Orisa's NFS mounts and the `ymir-backup` storage come back by themselves once the shares exist (the `nas-wait` boot gating and the Proxmox storage retry). Check `findmnt /mnt/dataYmir /mnt/pve/ymir-backup`. Restart the guests that failed because the bind mount was empty (`pct start`, orisa guide section 9).
5. **Ymir stacks.** From the controller: `git secret reveal`, then `ansible-playbook site.yml --limit nas --tags ymir --check` and without `--check` (acme). The acme state is back from `containers/volumes/acme`, otherwise the certificate is re-issued by DNS-01. Other Ymir stacks (speedtest, core-keeper, librespeed) are manual compose, restarted from their folders in this repo.
6. **Certificate.** Check that `containers/volumes/acme/certs/` holds a valid `fullchain.pem`, because rproxy and db read it over NFS. Expiry is checked by db's alert.
7. **Media.** Radarr, Sonarr and Lidarr re-queue what is missing. This takes days and is the one part that is deliberately not backed up. Jellyfin rescans.
8. **Check list:** `docs/orisa-proxmox-setup.md` sections 6 and 9, one nightly vzdump to Discord and mail, one `pg-backup` run, `ymir-backup` storage online, Jellyfin plays a file.

### 6.5 Total loss of orisa

1. Install Proxmox VE on the new disk, fixed IP `192.168.0.12`, bridge and bond (orisa guide section 4), and BIOS settings (SVM, IOMMU, power on after AC loss).
2. Pull the files from `data/host-config/orisa-<date>.tar.zst` (section 1.3) and re-add the NFS storage `ymir-backup`.
3. From the controller, `ansible-playbook site.yml -K --check --diff`, then without `--check`. The README warns that a full host rebuild has never been tested: the first real run finds out.
4. Restore the guests from `ymir-backup` (6.2). Stateless guests (rproxy) can be re-created by `--limit`.
5. Re-do the unmanaged steps listed in [`../ansible/README.md`](../ansible/README.md), "Limits": ACME certificate and OVH credential, Discord notification target, 2FA, API token.

### 6.6 Both lost

Do 6.4, then 6.5, from the drive. This is the case the off-site drive exists for.

## 7. Security

- **No encryption (owner decision 2026-12-18).** The task is not encrypted, so anyone who holds the drive can read every file on it: PostgreSQL password hashes, the Proxmox host config (tokens, SMB credentials), unencrypted Home Assistant backups and the personal files in `homes`. Do not leave the drive where a stranger can take it. Keep the `docker` folder (`acme.secrets.env` in plain text) out of the source list, because the repo rebuilds it with `git secret reveal` and the Ansible `ymir` tag. The Proxmox host-config tar (section 1.3) holds PVE tokens and SMB credentials: leave it out of the first run unless the drive stays at a place you trust. The gain: there is no password to lose, and the archive opens with Hyper Backup Explorer on any PC, with or without Ymir.
- **Physical separation.** Keep the drive in a different room at least, ideally outside the home or in a fireproof box. A drive in the rack case dies with the rack (fire, water, power surge, theft).
- **Plugged in only during the run.** Eject after each run, so a ransomware infection or a DSM error cannot reach the only off-line copy.
- **Alerts without secrets.** The heartbeat message carries only a number. The Discord webhook stays in `nut/discord.env` (git-secret) and `/etc/nut/discord.env` on orisa.
- **DSM account.** The Hyper Backup task runs as DSM. Keep the DSM admin account protected with 2FA.

## Not verified here

- No DSM, Ymir or orisa access was used. All DSM screens, labels, folder sizes and the Hyper Backup behaviour are from the owner's numbers, the repo and Synology's public pages and forum, not from a running system.
- Whether a plug-in trigger exists in the owner's Hyper Backup version (2.2).
- Whether subfolders of a share can be ticked as sources (2.1 step 4), the Hyper Backup log location (4.3), and whether the restore dialog offers a different destination (5).
- What `parr_backup` contains, which other shares exist on Ymir, where the Home Assistant backups go, and how the GPG key was created.
