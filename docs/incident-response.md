# Incident response: the first hour

For a suspected compromise of the lab (unknown login, odd Discord alert, a service doing something nobody asked for). Written 2026-12-21 from [security-review-2026-12.md](security-review-2026-12.md). Keep a printed or phone copy: the lab may be down when this is needed.

Order: **contain, preserve evidence, find out how, rotate, rebuild, debrief.** Prefer the smallest step that stops it, and stop a container or guest instead of deleting it: it is the evidence.

## 1. Contain

- Nothing is forwarded to the internet (UniFi port forwards: none, UPnP off), so the way in is usually a LAN or VPN device, a leaked key or a malicious container. Start there.
- Suspect VPN: UniFi > Settings > VPN, disable WireGuard `Asphodel` (and `One-Click VPN`).
- Suspect a LAN or IoT device: UniFi > Clients > block the client.
- Suspect a guest: on orisa, `pct stop <vmid>` (guest VMID = `1` + last octet). Do not `pct destroy`.
- Suspect a container: `docker stop <name>` on its guest. Do not `docker rm`.
- Suspect a secret leaked: rotate it (step 4) before anything else if it is public (Discord webhook, GitHub token).

## 2. Preserve evidence

Copy to a dated folder on another machine **before** cleaning:

```bash
d=evidence-$(date +%F); mkdir -p $d
# on the suspect guest (ssh gart@192.168.0.<n>)
sudo journalctl --since "72 hours ago" > $d/journal-<guest>.txt
sudo docker ps -a --no-trunc > $d/containers-<guest>.txt
sudo docker logs <name> --timestamps > $d/<name>.log 2>&1
last -a | head -50 > $d/last-<guest>.txt
```

Loki (`monitoring`, 14 days) and Prometheus (15 days) hold the rest: export what you need from Grafana Explore before retention removes it. Traefik access logs are in Loki (`{container="traefik"}`); the arr routers do not log (by design, see [security-notes.md](security-notes.md)).

## 3. Find out how

Questions: which device or account, which door (LAN, VPN, a container with the Docker socket), since when. Places: `journalctl -u ssh`, `last`, Traefik access logs, UniFi client history and events, Grafana alerts around the first odd time.

Known soft spots to check first: the two containers on `arr` with the Docker socket (`homarr`, `gluetun-qbt-watchdog`), unauthenticated Prometheus and Loki on the LAN, `gart`'s SSH key (passwordless sudo on every guest).

## 4. Rotate, most powerful first

1. The `gart` SSH key and GPG key (every guest trusts the key), then the Proxmox `root@pam` and `gart@pam` access.
2. Discord webhook (`nut/discord.env`, `monitoring/.env`), S3 credentials for drogo, Synology admin and SNMP users.
3. Database passwords (`postgres/db-passwords.env`), Valkey ACL users, Grafana admin, Traefik dashboard login.
4. App API keys: procedure in [security-notes.md](security-notes.md). Search **every** consumer, Home Assistant included.

Never print a secret while doing this (no `cat` of env files, no `docker exec ... env`).

## 5. Rebuild

Guests are redeployable: [ansible/README.md](../ansible/README.md), "Adding a guest". Reinstall a compromised guest instead of cleaning it. Restore data from a backup taken **before** the first odd time:

| Data | Backup | Note |
|---|---|---|
| All guests | Proxmox job `nightly-ymir`, vzdump to Ymir 02:00 (7 daily, 4 weekly, 3 monthly) | restore never tested. orisa can write to this share, so an attacker on orisa can reach it |
| Paperless | Hyper Backup to drogo 05:00, drogo to S3 weekly | restore never tested |
| Matrix | 03:45 nightly to Ymir | restore never tested |
| PostgreSQL | `pg_dump` nightly 03:30 to Ymir `data/postgres_backup` | restore never tested |
| Proxmox host config | none | rebuilt from Ansible |
| Ymir | Hyper Backup to a USB disk, monthly, manual, not encrypted | the copy an attacker cannot reach online |

## 6. Debrief

Fix the way in, then write down what happened and what changed in [security-notes.md](security-notes.md).
