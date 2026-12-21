# Security review, December 2026

Status: written and partly applied on 2026-12-21. Branch `docs/security-review`. Sections: [1 Source](#1-the-source) · [2 Inventory and gaps](#2-our-lab-against-the-source) · [3 Debate](#3-debate) · [4 Verdicts](#4-verdicts) · [5 Plan](#5-plan) · [6 What was done](#6-what-was-done-and-how-it-was-checked).

Method: the source repo and every document it contains were read in full; its links were followed one level (titles and claims only for news items, they are not load-bearing for us). Our repo (main `b74e767`) was read, and the live lab was checked read-only: `sshd -T` and listening sockets on orisa and the eight guests, Docker container settings on the Docker guests, Prometheus, the UniFi firewall, zones, port forwards and gateway settings, public DNS. No secret was printed. Fetched content was treated as data: the source repo contains no embedded instructions to an agent (searched for "ignore previous", "system prompt" and similar).

## 1. The source

[illhostitmyself/homelab-security-when-not-if](https://github.com/illhostitmyself/homelab-security-when-not-if) (MIT) accompanies the video [AI Will Attack Your Homelab (Here's My 3-Tier Fix)](https://www.youtube.com/watch?v=nNwK1DQ6B98). It is a checklist plus ten small examples, written for a Kubernetes and Tailscale lab with some public apps behind a tunnel. The README itself says the examples are untested illustrations.

Thesis: assume a breach, and limit the damage. Three tiers, each covering the failure of the previous one:

1. **Gate** ([tier-1-gate.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/tier-1-gate.md)): count doors, fail closed, scan from outside, bind Docker ports on purpose, VPN not port forwards, wildcard certificate and split DNS, SSO with 2FA, SSH keys only, unattended security updates, pinned images.
2. **Contain** ([tier-2-contain.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/tier-2-contain.md)): non-root, read-only, no capabilities, no `docker.sock`; a DMZ node for public apps; one database user per app; secrets out of git history; egress filtering; separate VLANs; give AI agents their own weaker identities.
3. **Assume breach** ([tier-3-assume-breach.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/tier-3-assume-breach.md)): enough log retention and disk, alerts on what an attacker must do, a dead man's switch, 3-2-1 backups with one append-only off-site copy, scheduled restore tests, a written first-hour plan.

Other files: [audit-checklist.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/audit-checklist.md) (the fastest start), [attack-path.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/attack-path.md), [example-audit.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/example-audit.md) (anonymised real audit: stale collaborators, a shared default DB password in git, a placeholder encryption key, anonymous SMB on the backup share, an allow-all VPN rule above the narrow one, a hardening role that was never included), [incident-response.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/incident-response.md), [case-studies.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/case-studies.md), [further-reading.md](https://github.com/illhostitmyself/homelab-security-when-not-if/blob/main/docs/further-reading.md) and `examples/01` to `10` (Docker port binding, Tailscale policy tests, SSH hardening, unattended upgrades and Renovate, hardened container, Pod Security, DB per app and `scan-history.sh`, NetworkPolicies, Prometheus/Loki alerts with a `Watchdog`, restic restore test).

Linked material, read one level deep: Docker docs on packet filtering (published ports skip `ufw`: confirmed, matters to us only for who on the LAN can reach a port); the Unit 42 honeypot study (80 % of exposed honeypots compromised in 24 h); Mandiant M-Trends 2026 (time-to-exploit negative: exploited before a patch exists); Anthropic's report on AI-assisted espionage; SentinelLABS on 175 k exposed Ollama hosts (a bind-to-all-interfaces mistake); Sophos on compromised backups in ransomware cases; LastPass (an unpatched Plex on a home machine) and the Nx supply-chain attack. The case-studies file states carefully what each source does not show. Take-away used here: exposure and unpatched software are the entry points, and backups the attacker can reach are the loss multiplier.

What does **not** transfer: Kubernetes (Pod Security, NetworkPolicy, etcd, RBAC alerts), Tailscale policy tests, Argo CD containment, a CDN tunnel, DMZ node. We have none of these.

## 2. Our lab against the source

Facts checked on 2026-12-21. "Door" status: nothing is forwarded (UniFi port forwards: none; UPnP and NAT-PMP off; today's external scan showed only the Freebox's own ports).

| # | Check (source tier) | Our state | Gap | Severity |
|---|---|---|---|---|
| 1 | Count doors, scan from outside (T1) | Port forwards none, UPnP off on the UniFi gateway. Scan: Freebox 53/tcp, its HTTPS remote admin port (Freebox OS), its HTTP remote admin port (Freebox OS remote admin, **plain HTTP**) | Freebox admin reachable from the internet. Not in any repo doc | **High**, owner |
| 2 | Fail closed (T1) | Only `matrix` (lan-vpn) and the Traefik dashboard (lan-only + basic auth) carry a middleware. The other routers (`arr`, `grafana`, `ha`, `jellyfin`, `paperless`) are open to any source that reaches Traefik. Safe today only because nothing is forwarded | One forwarded port 443 would expose everything. Fix: an allow-list middleware on the `websecure` entrypoint | Medium (latent) |
| 3 | Docker bypasses the firewall (T1) | Published ports on `0.0.0.0` on every Docker guest: arr 9 ports (5055, 6767, 7575, 7878, 8080, 8083, 8686, 8989, 9696), monitoring 3000/3100/9090, paperless 8000, matrix 8008/8009, jellyfin 8096. No Proxmox or guest firewall (`pve-firewall` not in use). Traefik allow-lists are bypassed by going to the port | Anything on LAN (192.168.0.0/24) or the VPN reaches the apps and **Prometheus and Loki without any login**. Known and accepted in [monitoring.md](monitoring.md); the guest firewall is the open item of [auth-and-hardening-plan.md](auth-and-hardening-plan.md) | Medium |
| 4 | Admin only over VPN (T1) | Admin UIs are LAN only. WireGuard `Asphodel` 192.168.3.0/24 is the remote way in. A second VPN network `One-Click VPN` 192.168.7.0/24 was disabled on 2026-12-21 (see Follow-ups); Traefik `lan-vpn` allows only Asphodel | `One-Click VPN` was unused and is now disabled (owner decision 2026-12-21). Firewall policy for the Vpn zone not reviewed here | Medium, owner |
| 5 | Wildcard cert, split DNS (T1) | Wildcard certificate: yes (acme, Let's Encrypt). **Public DNS** (OVH) resolves our internal names (`grafana`, `chat`, `paperless`, `db`, `prometheus`, `ha`, `jellyfin`, ...) to `192.168.0.x`, and a wildcard record points everything else to our public IP | Anyone who knows the domain can list our service names and internal addresses (recon only, nothing is reachable). Internal names belong in UniFi DNS only (UniFi already has the records) | Low, owner (OVH zone) |
| 6 | SSO with 2FA (T1) | None. Each app has its own login. Authelia planned, not started | Accepted for a LAN-only lab with one admin. Grafana, Paperless, HA, Jellyfin, Matrix have own accounts. *arr apps: login depends on their own setting | Low |
| 7 | SSH keys only, limited users (T1) | All 8 guests: `PasswordAuthentication no`, `PermitRootLogin no`, `AllowUsers gart`, enforced by role `guest_admin` and checked with `sshd -T` today. orisa: password login off, root `prohibit-password`. Not restricted to a listen address | Good. `gart` has passwordless sudo on every guest (by design, role `guest_admin`): the key is root everywhere. Where the key lives (hardware or file) was not checked | Low, owner to confirm |
| 8 | Unattended security updates (T1) | **Not installed on any guest** (checked: package missing, no `20auto-upgrades`). 22 to 35 upgradable packages per guest. orisa: not installed either. 3 guests have a reboot pending (monitoring, paperless, matrix) | Real gap, the one the source's example audit also found. **Fixed on guests 2026-12-21**, orisa open | **High**, done for guests |
| 9 | Pinned images (T1) | 24 images in the repo's compose files. Floating: `:latest` for jellyfin, speedtest-tracker, librespeed, zigbee2mqtt, infisical, it-tools, core-keeper; `traefik:v3`, `valkey:8-alpine`, `nginx:alpine`, `acme.sh` without tag. On `arr` (parr stack, other repo) nearly all are `:latest` | A breaking or hostile release arrives with the next pull. Already noted in [auth-and-hardening-plan.md](auth-and-hardening-plan.md). No Renovate | Medium |
| 10 | Hardened containers (T2) | No `cap_drop`, `read_only` or `no-new-privileges` anywhere. Many containers run as root (arr apps via linuxserver PUID, jellyfin, paperless, tuwunel, traefik). Guests are **unprivileged LXC**, which is a real containment layer | Hardening flags absent. Highest value for the cost is low: unprivileged LXC already isolates from orisa | Low |
| 11 | No `docker.sock` (T2) | Repo: none, Traefik uses the file provider on purpose. **Live: `homarr` and `gluetun-qbt-watchdog` on `arr` mount `/var/run/docker.sock` read-write**, both on `:latest`. parr has a `socket-proxy` service, disabled by our override | A compromised Homarr (a large Node app, LAN only) becomes root of the `arr` guest, which holds the media and API keys. The source calls this out explicitly | **Medium to High** |
| 12 | DMZ, egress filtering (T2) | No public apps, so no DMZ needed. No egress filtering from guests. IoT VLAN 6 is in the `untrusted (internet)` zone, with a rule blocking it from gateway admin ports. Cameras VLAN: no internet except the NVR, no gateway access. Guest VLANs in the Hotspot zone | Good segmentation of IoT, cameras and guests. Guests of the lab can reach anything (needed for NFS, Postgres, Discord) | Low |
| 13 | DB per app, secrets out of config (T2) | Per-app Postgres roles and Valkey ACL users, TLS to Postgres, `pg_hba` limits sources. Secrets via git-secret (GPG, YubiKey), `.gitignore` covers plaintext. Rotated 12-21. History checked with patterns: no Discord webhook URL, private key block, AWS key or GitHub token in any commit (counts 0). `core-keeper/core.env` was committed once but holds only settings | `gitleaks` is not installed, so the check was by regex only. The 12-21 incident (apikey in Traefik logs, now off) is the kind the source describes | Low |
| 14 | AI agents have their own identity (T2) | Automation (Ansible, agents) uses the `gart` SSH key with passwordless sudo, and a UniFi API key that can edit the firewall | Not separable today. Agents' firewall changes are announced and approved case by case (see UniFi policy descriptions) | Low, owner decision |
| 15 | Logs long enough, store not full (T3) | Loki 14 days, Prometheus 15 days, monitoring disk 20 % used, Traefik access logs on (INFO). Alloy ships Docker logs only: **no SSH auth log or journal** | An intruder's SSH logins leave no trace outside the guest | Medium |
| 16 | Alerts on attacker steps (T3) | 14 health alerts (targets, disk, memory, 5xx, certs, Postgres, NAS RAID) to Discord. Nothing about logins, new users, or config changes. New: security updates stuck and reboot pending (section 6) | Detection is health-only. Cheap attacker-step alerts need the journal in Loki first | Medium |
| 17 | Dead man's switch (T3) | None. If monitoring dies, or the Discord webhook dies, nobody hears. `disk_alert` and `boot_alert` work without monitoring but also use Discord | Needs an outside service (Healthchecks.io free tier). Account needed | Medium, owner |
| 18 | Backups 3-2-1, append-only, off-site (T3) | vzdump of all guests nightly to Ymir (7/4/3). pg_dump nightly to Ymir. Matrix 03:45 to Ymir. Paperless to drogo 05:00. drogo to S3 weekly and `homes` daily. Ymir to USB monthly, **manual, unencrypted**, offline between runs | The USB copy is the append-only equivalent (offline). The Ymir share is writable from orisa, so a compromised orisa can delete the online copies. Last USB run date not alerted. The drogo `backup` share (paperless copy) was not in the S3 task as of 2026-12-18 | Medium |
| 19 | Restore test (T3) | Never done | "A backup you have not restored is a hope" | **High**, owner for the real restore |
| 20 | First-hour plan (T3) | None | **Written: [incident-response.md](incident-response.md)** | Done |
| 21 | Old collaborators on the deploy repo (T2) | Not checkable without the GitHub UI | Owner: Settings > Collaborators on `gartcimore/kornogHosted` and `gartcimore/parr` (parr is cloned by Ansible onto `arr` at a pinned commit) | Low, owner |
| 22 | Hardware keys on Git host, DNS, password manager (T1) | YubiKey for GPG exists, spare YubiKeys and GPG key expiry 2028-04-13 noted | Confirm GitHub, OVH, Let's Encrypt/OVH API, Freebox, UniFi and the password manager use a key or TOTP | Low, owner |

## 3. Debate

Three experts review the source against the lab described in section 2. **Sec** is the IT security engineer (threat model first), **Home** is a homelab practitioner (family users, one admin, things must keep working), **Ops** is a DevOps engineer (config as code, repeatable, verifiable). Threat model agreed at the start: no public service; realistic attackers are (a) a compromised device on the LAN or IoT, (b) a malicious or hijacked container image or update, (c) a stolen laptop or key, (d) ransomware reaching the NAS, (e) a mistake that opens a port. A targeted internet attacker is out of scope while nothing is forwarded.

### Topic A. Doors and fail-closed

**Sec:** The scan is the finding of the day. The Freebox remote admin HTTP port is plain HTTP: credentials in clear on the internet, and Freebox firmware is a real target. Everything else is closed, but "closed by absence" is the weak form. Our Traefik routers are open by default, the source's "private unless opened" rule says an entrypoint-level allow-list.
**Home:** Disable Freebox remote access, yes, it is a toggle. But do I need it? I use the VPN. An entrypoint-wide allow-list is a risk to the family: one typo in the source range and Jellyfin, Paperless and Matrix stop at 19:00. Also Traefik restarts, and every restart drops HTTPS for seconds.
**Ops:** We can test it. The allow-list lives in code (`rproxy/docker-compose.yml` entrypoint option plus one middleware file), `curl` from a LAN host and a VPN host before and after, and a Blackbox probe already alerts if any name stops answering within 5 minutes. Rollback is one `git revert` and a compose up.
**Sec to Home:** The risk you describe is real, but it only matters on the day someone forwards a port, which is the day it saves us.
**Home to Sec:** Then the middleware should list LAN and Asphodel only, the same two ranges the matrix route already uses, no more.
**Verdict: Freebox admin: adopt now (owner). Entrypoint allow-list: adapt, Next, applied by the owner in a quiet hour with the probe watching.**

### Topic B. Docker ports and guest firewall

**Sec:** 20 ports open to the LAN, two of them (Prometheus, Loki) unauthenticated, one (Postgres) protected by TLS and `pg_hba`. A single compromised phone on the Wi-Fi reaches Radarr's admin API. The source says bind to `127.0.0.1` or a VPN address.
**Home:** Binding to localhost breaks the Traefik route: Traefik is on another guest and calls `192.168.0.23:7878`. And LAN hosts like Home Assistant and the arr apps call each other by those ports. The Proxmox firewall rule from the earlier plan, "only rproxy and my desktop reach app ports", is the same idea with less breakage. But it is the kind of change that locks me out if I get it wrong, and I never tested it here.
**Ops:** Rules as code in the `lxc_guest` role (Proxmox firewall `.fw` files per guest), default input policy drop, allow list per guest from the IP inventory, SSH from the desktop and monitoring scrapes. Test one low-risk guest first (`valkey` or `monitoring`), with a console login as the escape. Needs orisa root, so the owner applies.
**Sec:** Fine, with one change: the first rule set protects only what has no login (Prometheus, Loki, node exporters, Valkey, Postgres) and leaves the user-facing apps alone for now, which is less to break.
**Verdict: adapt. Next: Proxmox firewall as code, starting with `monitoring`. Do not rebind ports.**

### Topic C. SSO (Authelia)

**Sec:** The source wants SSO with 2FA in front of everything. For us: family users, one admin, LAN only. SSO adds a single point of failure (if `auth` is down, the household is locked out) and a lot of work (the integration problems are already listed in the Authelia plan).
**Home:** Family members already struggle with one login per app. A second factor on top of Jellyfin or Paperless is a support call every week.
**Ops:** The only apps without a good login are the *arr UIs and qBittorrent. If the guest firewall keeps strangers off the LAN side, those are fine behind a lan-only middleware.
**Sec:** Agreed, as long as the admin accounts that can take everything down (GitHub, OVH, Proxmox, UniFi, password manager) have a hardware key or TOTP. That is where the source's advice applies.
**Verdict: skip Authelia for now (keep the plan file). Adopt hardware keys or TOTP on the admin accounts (owner check).**

### Topic D. Container hardening and the Docker socket

**Sec:** Two containers on `arr` hold `docker.sock` read-write, and are `:latest`. That is root on the guest for anything that breaks Homarr. The source says never mount it.
**Home:** Homarr uses it to show container status; the gluetun watchdog restarts the VPN and qBittorrent when the tunnel drops. Both are useful. Removing them breaks the dashboard tiles and the VPN self-heal.
**Ops:** parr ships a `socket-proxy` service. `arr/docker-compose.yml` no longer contains it (it was disabled and is now removed), so enabling it means adding the service back from parr's compose file. Enabling it gives Homarr a read-only API with only `containers` allowed, and the watchdog may need write calls, which the proxy must allow explicitly (to check). It is a compose change in a stack we pin from another repo, tested on the arr guest.
**Home:** And `cap_drop: [ALL]` plus `read_only` on 20 containers? No. linuxserver images break with a read-only root. The guests are unprivileged LXC already.
**Sec:** Accept: hardening flags only on containers we write ourselves or that are known-good (Traefik, Grafana stack, exporters), and as a batch with a test, not now.
**Verdict: socket: adapt, Next (socket-proxy, read-only for Homarr). Per-container flags: skip for the linuxserver images, adapt later for our own monitoring and rproxy stacks.**

### Topic E. Updates and pinning

**Sec:** Zero unattended updates, 22 to 35 pending patches per guest, and a lab that mounts media and keys. This is the cheapest, highest-value fix in the whole review.
**Home:** Auto-updates restarting Postgres at night worries me. And reboots.
**Ops:** Debian-Security origin only, no automatic reboot, the Docker repo is excluded (Docker updates restart every container, they stay manual). Postgres and Valkey are Debian packages, so a security update restarts them for seconds. Daily timer runs in the 06:00 to 07:00 window already, before the household is up. A Prometheus alert fires if updates stay pending for 36 hours and another when a reboot has been pending for 14 days.
**Sec:** And images: `:latest` is a bug. Pin by version or digest, but updating then needs a process.
**Ops:** Renovate with a minimum release age is the source's answer, and fits a GitHub repo. It is also one more service to trust and a PR stream to read. A lighter step: pin the seven `:latest` images in our compose files to the version running today, and review pins when Discord says an update is available.
**Home:** Pin the ones I do not babysit (Jellyfin, speedtest, it-tools). Keep the arr apps on latest, they move fast and break without notice anyway.
**Verdict: unattended security updates: adopt, done on guests. Image pinning: adapt, Next, own compose files only. Renovate: skip for now.**

### Topic F. Detection and the dead man's switch

**Sec:** We cannot tell a login from an intruder: SSH logs stay on each guest, nothing alerts on anything but health. And if Grafana or Discord dies we are blind with no notice.
**Home:** Nobody reads a noisy security channel. Five alerts that always mean something beat fifty.
**Ops:** Step one is shipping the journal (`ssh` unit) to Loki through Alloy, a config change on the existing agent. Step two is a Loki rule: an SSH login from a source outside 192.168.0.0/24 and 192.168.3.0/24, plus any new `useradd`. Both are rare events, so they stay quiet. The dead man's switch: Grafana sends a heartbeat to Healthchecks.io every few minutes, and Healthchecks mails the owner if it stops.
**Sec:** And the Kubernetes alerts (exec in a pod, RBAC) do not apply.
**Verdict: adapt. Journal to Loki and two attacker-step alerts: Next. Dead man's switch: adopt, needs an account (owner). K8s rules: skip.**

### Topic G. Backups and restore

**Sec:** The vzdump share and pg dumps sit on a NAS that orisa can write to. Ransomware on orisa or on a guest with the NFS mount reaches them, as the Sophos link says. The offline USB is our append-only copy, but it is monthly and manual, and nothing says when it was last done.
**Home:** The USB is a pain. I do it when I remember.
**Ops:** An alert on freshness: Ymir exposes SNMP, but Hyper Backup's last success is not in the standard MIB. Easiest: a Healthchecks.io ping from a Hyper Backup post-task script, or a manual "I did it" ping, plus a reminder. And the restore test: the source's script restores from restic. We use Proxmox and `pg_dump`, so the test is: restore one small guest (`valkey` or `paperless` to a spare VMID) from vzdump, and `pg_restore` the newest dump into a scratch database. Document the exact commands as a runbook once it works.
**Sec:** A restore test is the single item I would not drop. I would also encrypt the USB backup, since it leaves the building.
**Home:** Agree on the restore test. Encryption: only if I keep the key somewhere that survives a fire.
**Verdict: restore test: adopt, owner schedules a Saturday. USB freshness alert: adopt, with a healthcheck ping. restic and append-only rest-server: skip, we have an offline copy. USB encryption: adapt, owner decision on key storage.**

### Topic H. VPN policy tests, network policies, K8s, DMZ

**Sec:** Our VPN is UniFi WireGuard, not Tailscale. The source's idea is a test that fails if a VPN client reaches something it should not. Equivalent: after any UniFi firewall change, from a VPN device check that SSH to orisa and the NAS admin ports answer or not, as intended.
**Home:** Only the owner uses the VPN. Skip the framework.
**Ops:** A tiny script in the repo that runs from a VPN device and from the IoT VLAN and prints expected versus actual for ten host:port pairs would give us the "test" at almost no cost. It needs a device on each network.
**Verdict: Tailscale tests: skip. A reachability matrix script: adapt, Later. Kubernetes, DMZ, NetworkPolicy, Pod Security: skip (not our stack).**

### Topic I. AI agents with their own identity

**Sec:** The source warns that an agent running as you has your keys. Here agents hold the `gart` SSH key and a UniFi API key that can change the firewall.
**Home:** That is how the lab gets built. Every firewall change by an agent is announced and approved first.
**Ops:** What we can do cheaply: a separate SSH key for automation (revocable on its own, in `authorized_keys` of the guests) and a read-only UniFi API key for audits. Both are easy. A narrower sudoers rule is not realistic for Ansible.
**Verdict: adapt, Later: separate revocable keys for automation and a read-only UniFi key. Owner decision.**

## 4. Verdicts

| Source recommendation | Verdict | Reason tied to our lab |
|---|---|---|
| Count doors, scan from outside | **Adopt** (done today, repeat quarterly) | It found the Freebox admin ports |
| Close Freebox remote admin | **Adopt** (owner) | Plain HTTP admin on the internet, no use for it with Asphodel |
| Fail closed at the entrypoint | **Adapt** (Next) | Same ranges as the matrix route, applied in a quiet hour |
| Bind ports to localhost / VPN address | **Adapt** as Proxmox firewall rules | Traefik is on another guest; rebinding breaks routes |
| SSO with 2FA everywhere | **Skip** for now | One admin, LAN only, family friction, single point of failure |
| Hardware keys on admin accounts | **Adopt** (owner check) | The accounts that can take everything down |
| Wildcard certificate | Already done | |
| Split-horizon DNS | **Adapt** (Later, owner) | Remove internal records from the public OVH zone |
| SSH keys only | Already done, verified live | |
| Unattended security updates | **Adopt**, done on guests | 22 to 35 pending patches per guest |
| Pin images by digest | **Adapt** (Next) | Own compose files first; arr apps stay on latest |
| Renovate | **Skip** | Extra service, PR stream for one admin |
| Non-root, read-only, drop caps | **Adapt** | Our own stacks only; unprivileged LXC already isolates |
| No `docker.sock` | **Adapt** (Next) | Add parr's `socket-proxy` service back to `arr/docker-compose.yml` for Homarr and the watchdog |
| DMZ node | **Skip** | No public apps |
| One DB user per app, scan history | **Already done**; run gitleaks (Later) | Roles exist; regex scan clean |
| Egress filtering | **Skip** for guests; keep IoT and camera rules | Guests need broad egress; IoT and cameras are already isolated |
| Kubernetes PSA, NetworkPolicy, RBAC alerts | **Skip** | No Kubernetes |
| Tailscale policy tests | **Skip**; reachability matrix script **Later** | UniFi WireGuard |
| Logs and retention | **Adapt** (Next): ship the SSH journal to Loki | 14 days is fine, auth logs are missing |
| Attacker-step alerts | **Adapt** (Next) | Two quiet alerts after the journal ships |
| Dead man's switch | **Adopt** (owner account) | Monitoring and Discord are single points |
| 3-2-1 with append-only off-site | **Adapt** | The offline USB is our append-only copy; add freshness alert; consider encryption |
| Scheduled restore test | **Adopt** | Never done |
| First-hour plan | **Adopt**, written | [incident-response.md](incident-response.md) |
| AI agents' own identities | **Adapt** (Later) | Separate automation key, read-only UniFi key |

## 5. Plan

Effort in hours. **Owner** says what only the owner can do (sudo password on orisa with `-K`, Freebox or OVH UI, physical access, accounts or money).

### Now (low risk, high value)

| # | Item | Effort | Risk | Verify | Owner? | Status |
|---|---|---|---|---|---|---|
| N1 | Unattended Debian security updates on all guests (role `unattended_upgrades`, tag `updates`) | 1 h | Low: Debian-Security only, no auto reboot, Docker repo excluded; Postgres and Valkey restart for seconds when patched | `dpkg -l unattended-upgrades`, `20auto-upgrades`, `unattended-upgrade --dry-run`, idempotent re-run (`changed=0`), timer next run 06:31 | No | **Done 2026-12-21** on rproxy, jellyfin, arr, db, monitoring, valkey, paperless, matrix |
| N2 | Alerts: security updates pending over 36 h, reboot pending over 14 days | 0.5 h | Low: Grafana restart on `monitoring` only (rules file copied, container restarted) | Grafana healthy via Traefik, provisioning log shows no error, 16 rules loaded | No | **Done 2026-12-21** (applied by copying the file, the next `--tags stacks` run writes the same content) |
| N3 | Incident-response runbook for the lab | 1 h | None | Read by the owner; commands refer to existing paths and units | Review | **Done** ([incident-response.md](incident-response.md)) |
| N4 | This review, with the plan | 2 h | None | | Review | **Done** |
| N5 | Disable Freebox OS remote access (HTTP and HTTPS remote admin ports) | 0.1 h | Low: loses Freebox remote admin, the VPN replaces it | Re-scan from a phone hotspot: nothing but 53 answers; check 53/tcp is not an open resolver | **Freebox UI** (Paramètres > Gestion des accès, remote access off) | **Accepted 2026-12-21**: owner keeps HTTPS remote access; Freebox OS cannot turn off the HTTP port, which serves the login page in clear. Mitigations: only use the HTTPS remote URL, long unique password, re-check yearly. Port numbers are kept out of this public repo on purpose |
| N6 | Reboot the three guests with a pending reboot (monitoring, paperless, matrix) | 0.2 h | Low: seconds of downtime each, at a quiet hour | `/var/run/reboot-required` gone, Blackbox probes green | Owner or approve a time | Open |
| N7 | Unattended updates on orisa | 0.3 h | Low: Debian-Security only, no reboot, no PVE or kernel packages | `ansible-playbook site.yml --limit orisa -K --tags updates --check --diff`, then without `--check`; `apt-config dump` shows the origin | **sudo password on orisa (-K)** | Open |
| N8 | Check collaborators on `kornogHosted` and `parr`; hardware key or TOTP on GitHub, OVH, UniFi, Freebox, password manager | 0.5 h | None | | **Accounts** | Partly done 2026-12-21: collaborators checked, 2FA inventory below (see Follow-ups) |

### Next (this month)

| # | Item | Effort | Risk | Verify | Owner? | Status |
|---|---|---|---|---|---|---|
| X1 | **Restore test** of one guest from vzdump to a spare VMID and one `pg_restore` of the newest dump into a scratch database; write the commands into [ymir-backup.md](ymir-backup.md) | 2 h | Low (spare VMID, scratch DB) | Guest boots, Paperless data readable, row counts match | **orisa root, a quiet Saturday** | Open |
| X2 | Dead man's switch: Healthchecks.io check, Grafana always-firing rule posting to it, mail to owner | 1 h | Low | Stop the rule: mail arrives within the grace time | **Free account** | Open |
| X3 | USB backup freshness: a ping to a Healthchecks.io check after each Ymir USB run, alert after 40 days | 0.5 h | None | | **Physical access to the USB run, account** | Open |
| X4 | Ship the `ssh` journal to Loki (Alloy `loki.source.journal`), then two alerts: SSH login from outside 192.168.0.0/24 and 192.168.3.0/24, new user created | 3 h | Low: Alloy change, restarts the agent per guest | Log in from a LAN host: appears in Loki. Test the alert by logging in from the VPN range (allowed) and checking it stays quiet | No (needs a quiet hour per guest) | Open |
| X5 | Docker socket: add parr's `socket-proxy` service back and use it for Homarr and the watchdog (read-only, `containers` only), pin both images | 3 h | Medium: Homarr tiles and VPN self-heal depend on it | Homarr shows container status, watchdog restarts gluetun in a test (stop the tunnel) | No (change in `arr/docker-compose.override.yml`), apply in a quiet hour | Open |
| X6 | Entrypoint allow-list on Traefik (`lan-vpn` middleware for `websecure`), with a probe on every name | 1 h | Medium: a wrong range cuts household access; HTTPS gap of seconds on restart | `curl` from LAN and Asphodel returns 200 on all 13 names; from a non-allowed source returns 403 | **Apply in a quiet hour** | Open |
| X7 | Pin the `:latest` images in our own compose files to the running version | 1 h | Low | `docker compose config` and the running tag match | No | Open |
| X8 | Proxmox firewall as code, starting on `monitoring`: input drop, allow SSH from the desktop and Prometheus scrapes, Prometheus and Loki only from the guests | 3 h | **Medium to High**: can cut access | Console login ready; check each allowed path before enabling | **orisa root, console access** | Open |

### Later

| # | Item | Effort | Risk | Owner? |
|---|---|---|---|---|
| L1 | Remove internal names from the public OVH zone (UniFi DNS keeps them); `One-Click VPN` disabled 2026-12-21 | 1 h | Low to Medium: acme DNS-01 must keep working | **OVH zone: owner in OVH UI; One-Click VPN: done (disabled)** |
| L2 | Run gitleaks over the full history (`brew install gitleaks`) | 0.3 h | None | Done 2026-12-21 for `kornogHosted` and `parr`: no real secret (see Follow-ups) |
| L3 | Reachability matrix script, run from a VPN device and the IoT VLAN after firewall changes | 2 h | None | Needs a device per network |
| L4 | Separate revocable SSH key for automation; read-only UniFi API key for audits | 2 h | Medium: break Ansible if keys are wrong | Owner decision |
| L5 | Encrypt the Ymir USB backup; store the key off the NAS | 1 h | Medium: lose the key, lose the backup | **Owner decision** (key storage) |
| L6 | Authelia (existing plan), only if more users or remote access arrive | 8 h | Medium | Owner decision |
| L7 | Hardening flags on our own stacks (Traefik, monitoring, exporters): `no-new-privileges`, `cap_drop: ALL` where it runs | 3 h | Low to Medium | No |
| L8 | Quarterly: external scan, restore test, collaborator review, key expiry (GPG 2028-04-13) | 1 h | None | Calendar entry |

Already floated ideas map as follows: restore test = X1; Proxmox host-config backup = add to X1 (`/etc/pve` and `/etc/network/interfaces` copy to Ymir), cheap but not done here; USB freshness alert = X3; Authelia = L6 (skip for now); spare YubiKeys and GPG expiry = N8 and L8.

## 6. What was done and how it was checked

- **N1** (branch `docs/security-review`): new role `ansible/roles/unattended_upgrades` and a play in `ansible/site.yml` (tag `updates`, hosts `proxmox:guests`). Config: `Origins-Pattern` only `Debian-Security` of the running codename, `Automatic-Reboot false`, `Remove-Unused-Dependencies false`, `20auto-upgrades` enabling the daily run. Applied with `ansible-playbook site.yml --limit <guest> --tags updates`, first `--check --diff` on `rproxy`. Checked: package present on all 7 guests, `20auto-upgrades` content, `unattended-upgrade --dry-run -v` on `rproxy` (lists the pending patches, installs nothing, `libzstd1` stayed at the old version), a second run reports `changed=0`, and the `rproxy` containers were still up. Not run: the first real upgrade (the timer fires 2026-12-22 about 06:30). The role was not applied to orisa and `zigbee` (not created).
- **N2**: two rules added to `monitoring/grafana/provisioning/alerting/rules.yml` (`security-updates-stuck`, `reboot-required-14d`), using metrics node_exporter already exports (`apt_upgrades_pending`, `node_reboot_required`; both verified on `monitoring`). The file was copied to `/opt/monitoring/grafana/provisioning/alerting/rules.yml` (previous copy kept as `/root/rules.yml.bak-20261221` on the guest) and only the `grafana` container was restarted (about 45 s without Grafana, Prometheus and Loki untouched). Checked: YAML parses with 16 rules, provisioning log shows "finished to provision alerting" with no error, `/api/health` 200, `https://grafana.kornoglab.fr/login` 200. Not checked: that the rules evaluate (the first evaluation is a pending state for 36 h and 14 days by design).
- Monitoring row added to [monitoring.md](monitoring.md); pointers added to [security-notes.md](security-notes.md).
- Not changed on purpose: UniFi firewall, SSH configuration, Freebox, Traefik, any container.
- Reviewed and found fine, no change: SSH hardening (all guests), no forwarded ports, UPnP off, IoT and camera segmentation, per-app DB roles, `docker.sock` absent from our own stacks.
- Limits of this review: the Freebox was not inspected (owner UI); Home Assistant OS and Ymir/drogo DSM settings were not audited; the USB backup date, S3 bucket versioning and Object Lock were not checked; no authenticated scan was run.

## Follow-ups 2026-12-21

**N8, accounts and 2FA**
- GitHub: YubiKey. UniFi: TOTP. OVH: probably TOTP (owner to confirm). Freebox: no 2FA available, which reinforces N5 (disable Freebox OS remote access). Password manager: not checked.
- Collaborators: `gartcimore/kornogHosted` and `gartcimore/parr` each list only `gartcimore` (admin). Deploy keys and outside-collaborator invitations were not readable with the available tools: check in repo Settings.

**Repo visibility and L2 (gitleaks, full history)**
- On 2026-12-21 both `gartcimore/kornogHosted` (created 2026-03-24) and `gartcimore/parr` are still **public** (unauthenticated API returns 200, `visibility: public`). Stars and forks are 0 for both. kornogHosted is not private yet. Decision for the owner: make it private (GitHub Settings, Danger Zone) or accept it.
- gitleaks 8.30.1 over the full history (mirror clones, 152 and 86 commits), `--redact`: `parr` 0 findings. `kornogHosted` 9 findings, all false positives: 8 in `.gitsecret/paths/mapping.cfg` (git-secret file name to hash mapping, not a secret) and 1 in `core-keeper/.env.sample` (empty `DISCORD_SERVER_STOP_MESSAGE=` line, no value). Secrets are stored as git-secret encrypted `*.secret` blobs. L2 is done. The public exposure still reveals hostnames, topology and file names. History was not rewritten.
- Other public repos of the account (`config`, `ha-docs`, `kornog-ha-dashboard`, `rawbot`, and older ones) were not scanned.

**L1, One-Click VPN**
- Disabled on 2026-12-21 through the UniFi API; the API refuses to delete a VPN network, so the record remains (enabled: false). Delete it in the UniFi UI (Settings, VPN) if wanted. No active or inactive remote users, no client on 192.168.7.0/24, no port forward, no firewall policy specific to it. `Asphodel` 192.168.3.0/24 untouched and enabled.
- Recreate notes: WireGuard server `One-Click VPN`, subnet 192.168.7.1/24, listen port 51822/UDP on interface wan, local WAN IP any, zone `Vpn`, setting preference auto, no alternate address. Keys are generated by UniFi on creation; peers/profiles need to be recreated. To re-enable: set it enabled in UniFi UI.
- Port 51822 (and 51820) show `filtered` over TCP from orisa. WireGuard is UDP, so this is not conclusive. The WAN address seen by UniFi is 192.168.1.123 (behind the Freebox), so exposure depends on Freebox port forwarding, which is not checked here.
