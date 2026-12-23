# Doco-CD evaluation

Status: the evaluation (sections 1 to 8) was read from the documentation and not tested, written 2026-12-21. The pilot was approved and applied on 2026-12-23, see "Pilot status" at the end.

## Summary

- **What it is.** [Doco-CD](https://doco.cd/latest/) (`ghcr.io/kimdre/doco-cd`) is a small GitOps agent for Docker Compose. It runs as one container with the Docker socket mounted, polls a Git repository (or receives a webhook), and runs the equivalent of `docker compose up -d` when the commit changes. A `.doco-cd.yml` file in the repo lists the stacks.
- **Fit.** Partial. It would replace the Ansible `stacks` step and the manual apply, but it turns GitHub into the control plane of every guest, and our update plan ([arr-updates.md](arr-updates.md)) deliberately keeps a human gate with a backup before each apply. It adds a read-write Docker socket on each guest where [X5](security-review-2026-12.md) is trying to remove them.
- **Verdict.** Pilot, narrowly, and only with a dedicated `deploy` branch. Do not adopt for `arr` (parr plus override) or for secrets-heavy stacks yet. Skipping is also defensible: with one admin and about seven stacks that change a few times a month, Ansible already works.
- **Pilot.** The `alloy` log agent on the `monitoring` guest, polling a `deploy` branch, metrics scraped by our Prometheus. About 2 hours, undone in 10 minutes. Section 5.

## 1. What Doco-CD is, and its maturity

| Item | Finding | Source |
|---|---|---|
| Function | Pulls a repo, resolves secrets, builds, then deploys Compose projects; webhook or polling; reconciliation restarts containers on `die`/`unhealthy`/`oom` events | [Core Concepts](https://doco.cd/latest/Core-Concepts/) |
| License | Apache-2.0 | [GitHub API](https://api.github.com/repos/kimdre/doco-cd) |
| Age and size | Repo created 2024-07-18, about 2,100 stars, 15 open issues | GitHub API |
| Release cadence | v0.144.0 on 2026-12-21, v0.143.0 on 12-20, v0.142.0 on 12-17: a release every one to three days | [Releases](https://github.com/kimdre/doco-cd/releases) |
| Stability | Version 0.x. "Versions prior to v1.0.0 can contain breaking changes anytime." Only the latest version gets fixes. Some releases change the on-disk layout (v0.120.0) | [Security policy](https://doco.cd/latest/Security/), [Migrating](https://doco.cd/latest/Migrating-from-Docker-Compose/) |
| Maintainers | One main developer (`kimdre`, about 1,200 commits). The next human contributor has about 27. Renovate adds about 1,100 | [Contributors](https://github.com/kimdre/doco-cd/graphs/contributors) |
| Image | Distroless, no shell, no `gpg` binary | [Known limitations](https://doco.cd/latest/Known-Limitations/), [Encryption](https://doco.cd/latest/Advanced/Encryption/) |
| Press | Techno Tim, 2026-12-19, "GitOps for Docker Compose with Doco-CD" | [post](https://technotim.com/posts/doco-cd/) (only the page header was readable by the fetch tool, so not used as evidence) |

Operational consequence: pinning a version is mandatory, and staying on the latest release is mandatory too (no backports). That is a weekly Renovate PR for the tool that holds the socket.

## 2. How it would work for us

### 2.1 One instance per guest, or one central

Doco-CD can deploy to several hosts from one instance with [Docker contexts](https://doco.cd/latest/Advanced/Docker-Contexts/) (TCP+TLS or `ssh://user@host`). Central means a single SSH key that is root-equivalent on every guest, stored on one machine. Per guest means seven small containers, each holding only its own guest's socket.

**Recommendation: one instance per guest.** It matches how Ansible already treats each guest as independent, it keeps the blast radius to one guest, and it has no cross-guest credential. With one repo, every instance would read the same root `.doco-cd.yml`, so each instance sets `target: <guest>` in its poll config and reads `.doco-cd.<guest>.yml` ([Migrating, section 4](https://doco.cd/latest/Migrating-from-Docker-Compose/)). `db` (.26) and `valkey` (.29) have no Docker and stay out.

### 2.2 Polling, not webhook

Everything is LAN-only with no port forwards, so a GitHub webhook cannot reach it. Polling is outbound only ([Getting Started](https://doco.cd/latest/Getting-Started/)): interval default 3 minutes, minimum 10 seconds, and a public repository needs no token. Use polling at 5 minutes. Keep the webhook off, so there is no `WEBHOOK_SECRET` to leak and no inbound path.

### 2.3 Repo layout and `.doco-cd.yml`

The repo already has one directory per stack (`monitoring/`, `rproxy/`, `alloy/`, ...). Each target file lists documents separated by `---`:

```yaml
# .doco-cd.monitoring.yml  (sketch from the docs, untested)
name: alloy          # must equal the running Compose project name, it cannot be renamed later
working_dir: alloy
reference: deploy
```

Points from the docs that matter here:

- `name` is the adoption key. Ansible runs Compose from `/opt/<stack>`, so the project name is the directory name (`alloy`, `monitoring`). Use the same names, otherwise Doco-CD creates a second set of containers.
- Every revision is deployed from its own copy under `/data`. A relative bind mount that holds data is lost on the next revision. Relative bind mounts that hold config (Prometheus and Grafana provisioning, `config.alloy`) are fine and trigger a recreate when the file changes. Check each stack for data behind a relative path before adopting it.
- The first deployment recreates every service of an adopted stack. Plan a short downtime per stack.
- `remove_orphans` defaults to true, so a container of that project that is not in the compose files is removed.
- With `repository_url:` set, a stack can be deployed from another repository, with `reference:` (branch or tag) and `working_dir:`. See [Deploy Settings](https://doco.cd/latest/Deploy-Settings/).

### 2.4 Can it deploy parr plus our override?

Partly, and not simply. The `repository_url` setting clones the compose files from parr (`gartcimore/parr`), and `compose_files` are taken from that repository's `working_dir`. Our `arr/docker-compose.override.yml` lives in this repo, so it cannot be listed next to parr's files the way Ansible copies it into `/opt/parr`. Two routes, both untested:

1. A small compose file in this repo that uses Compose's `include:` with a remote git URL for parr plus the override (the Doco-CD docs mention `project_directory: .` for remote includes).
2. Move the 11 pinned images into parr itself and drop the override.

parr's `.env` (git-secret today) and `arr.service` (`systemctl restart arr` restarts gluetun and qBittorrent together) also need an answer. `arr` is the hardest stack and the one our update plan cares most about, so it should be last, or never.

### 2.5 Secrets: we use git-secret (GPG)

The Doco-CD image has no `gpg`, so it cannot read git-secret files. Doco-CD supports [SOPS](https://doco.cd/latest/Advanced/Encryption/) (age recommended, post-quantum keys by default since age 1.4) and [external providers](https://doco.cd/latest/External-Secrets/) (OpenBao, Bitwarden, 1Password, AWS, Infisical, and others). Options:

| Option | What changes | Cost |
|---|---|---|
| A. Hybrid (recommended for the pilot and probably after) | Ansible keeps decrypting `*.secret` and writing `.env` on the guest, as today. Doco-CD only owns the compose files. The `.env` is mounted into the Doco-CD container and referenced with an absolute `env_files:` path (absolute paths are read as given from the container filesystem, per [Deploy Settings](https://doco.cd/latest/Deploy-Settings/)) | Ansible stays in the loop for secrets, so "replaces Ansible" is only half true. Untested: mount path and interpolation |
| B. SOPS with age | Re-encrypt every `*.secret` as SOPS files, one age key per guest in a Docker secret. The public repo then holds ciphertext for good, so use a post-quantum key | Biggest migration, new key to back up, git-secret removed |
| C. Infisical | The repo has an `infisical/` stack and [valkey-infisical-plan.md](valkey-infisical-plan.md). Doco-CD has an [Infisical provider](https://doco.cd/latest/External-Secrets/Infisical/) | Depends on a plan that is not applied yet, and on Infisical being up when a deploy runs |

No `.env` or `*.secret` content is read for this document.

### 2.6 Notifications and metrics

Notifications go through an [Apprise](https://doco.cd/latest/Advanced/Notifications/) container (Discord is supported by Apprise), which means one more container. [Prometheus metrics](https://doco.cd/latest/Endpoints/Metrics/) exist (`doco_cd_deployments_total`, `doco_cd_deployment_errors_total`, `doco_cd_poll_errors_total`, `doco_cd_poll_duration_seconds`, `doco_cd_sync_window_blocked_total`). Our Grafana already alerts to Discord, so alert on those metrics and skip Apprise.

## 3. What it replaces, and how it combines with Renovate

| Today | With Doco-CD |
|---|---|
| `ansible-playbook site.yml --tags stacks --limit <guest>` copies compose files | The poll copies them (artifact storage under `/data`) and runs Compose |
| `.env` rendered from git-secret | Unchanged under option A (Ansible), or SOPS or Infisical |
| `systemd_unit` (`arr.service`, `monitoring.service`) runs `docker compose up` at boot | Compose `restart:` policies, plus a poll at start ([Migrating, section 6](https://doco.cd/latest/Migrating-from-Docker-Compose/)). Units become unnecessary but `cert_watch` timers and `docker_host_log_tag` still need Ansible |
| Guest creation, Docker install, host hardening | Not replaced. `lxc_guest`, `proxmox_host` and the Docker setup stay in Ansible |
| Renovate PR, apply from branch, merge | See below |

Doco-CD's own [Renovate page](https://doco.cd/latest/Advanced/Renovate/) assumes Renovate PRs merge to the deployed branch, with patch updates automerged. That is the automerge-equivalent we decided against in arr-updates.md (no automerge, backup before Sonarr/Radarr/Homarr migrations). To keep the gate:

- **Poll a `deploy` branch, not `main`.** Merging a Renovate PR into `main` deploys nothing.
- **Apply from the branch, then merge** still works: `git push origin <feature-branch>:deploy` is the apply (it must be a fast-forward of `deploy`), the poll deploys it within 5 minutes, then merge the PR to `main` and fast-forward `deploy` to `main` if they differ. The habit is preserved, but the apply is now `git push` instead of `ansible-playbook`. Apply is no longer synchronous: you read the logs or the metric to see it finished.
- **Sync windows** ([docs](https://doco.cd/latest/Advanced/Sync-Windows/)) are set on the Doco-CD container, not in the repo, so a commit cannot lift them. They only decide when a change may deploy. They do not run our backup pre-check. Not needed for the pilot.
- **Rollback is `git revert`, not moving the branch back.** Doco-CD skips a run whose revision is an ancestor of the deployed one ("stale"), so `git push --force origin <old>:deploy` does nothing unless `force_recreate` is set ([Migrating, section 5](https://doco.cd/latest/Migrating-from-Docker-Compose/)). Revert, push to `deploy`, wait for the poll. Image rollbacks after a database migration (Sonarr, Radarr, Homarr) still need the app backup or vzdump, exactly as in the Ansible flow.
- A floating tag does not redeploy when the registry moves. We pin `tag@digest` already, so this suits us.

## 4. Risks for us

1. **GitHub becomes the production control plane.** Doco-CD's own [trust model](https://doco.cd/latest/Security/) says anyone who can push to a deployed repository has root-equivalent access to the Docker host (privileged containers, host bind mounts, the socket). `kornogHosted` is public and polling is outbound, so LAN-only gives no protection against this. Today a compromised GitHub account changes files but nothing reaches a guest until the owner runs Ansible. With auto-deploy, a malicious commit on the polled branch (stolen token or session, a compromised Renovate app, a merged PR nobody read) is a root shell on the guest within one poll, and on the `arr` guest it sits next to the VPN credentials. The docs mention no commit-signature verification for Git sources (I found none in the pages read; the [OCI trust policy](https://doco.cd/latest/Advanced/OCI/Trust-Policy/) covers OCI artifacts, not Git). Mitigations that exist: a protected `deploy` branch with required PR review and no force push, passkey or hardware-key 2FA on the GitHub account, no webhook, no API keys, `PASS_ENV` off, a single guest first, sync windows.
2. **Another read-write Docker socket per guest.** The security review (X5) wants fewer. A [socket proxy](https://doco.cd/latest/Advanced/Docker-API-Permissions/) can deny `exec`, `build`, `plugins`, but Doco-CD must create containers, so the proxy cannot stop it, or a malicious commit, from creating a privileged container. It limits the damage of a bug in Doco-CD, not of a bad commit. Pre-1.0 software with one maintainer, a release every few days, and no backports holds this socket.
3. **Update treadmill and migration surprises.** Only the latest release is supported, and breaking changes can come in any 0.x release, so the tool needs the same weekly pin-and-read-the-notes routine as the apps. Adoption recreates every service once, relative bind mounts holding data are lost silently, a project name mismatch creates duplicate containers, and `remove_orphans` deletes extra containers. Failed deployments retry on every following poll unless a retry limit is set, and reconciliation restarts containers on events, which overlaps with our Grafana alerts for unhealthy containers.

Lower-ranked: git-secret is not readable (section 2.5), the Doco-CD `/data` volume holds decrypted SOPS secrets until garbage collection, and a second control path (Ansible for guests and secrets, Doco-CD for compose files) is more to explain than one.

## 5. Verdict from three angles

| Angle | Verdict | Reason |
|---|---|---|
| IT security | Pilot only, `deploy` branch with protection | Push-to-root on a public repo is the main new exposure. Acceptable on one guest with a protected branch and hardware-key 2FA. Not acceptable on `arr` before X5 |
| Homelab operator | Pilot, low priority | The benefit is mostly "merge and it is live". With one admin and weekly Renovate PRs, the gain over `ansible-playbook --tags stacks` is small and the new failure modes are real |
| DevOps | Pilot, then decide | Reasonable GitOps tool, Apache-2.0, healthy release rate, good docs (migration guide, sync windows, metrics). Not mature (0.x, single maintainer). Keep Ansible for host and secret management and let Doco-CD own only compose files |

**Overall: pilot, do not adopt yet.** Re-decide after four weeks of the pilot.

## 6. Smallest safe pilot

**Target:** the `alloy` stack on the `monitoring` guest (.27). It is stateless (the Docker JSON log files are read-only inputs), already pinned `tag@digest`, mounts no Docker socket, has no secret, and a failure costs a gap in logs for that guest, not a service. It is in Renovate's scope already.

**Steps** (each on a feature branch, applied with Ansible from the branch as usual, then merged):

1. On GitHub, create a `deploy` branch from `main` and protect it: pull request required, no force push, no deletion. Turn on a passkey or hardware key for the account if not already. (Owner, 10 minutes.)
2. Add `doco-cd/docker-compose.yml` to the repo (Option B standalone from [Getting Started](https://doco.cd/latest/Getting-Started/)), image `ghcr.io/kimdre/doco-cd:<version>@sha256:<digest>`, `restart: unless-stopped`, `cap_drop: ALL`, `no-new-privileges`, a named `/data` volume, the keep-the-image healthcheck, and:
   - `POLL_CONFIG`: `url: https://github.com/gartcimore/kornogHosted.git`, `reference: deploy`, `interval: 300`, `target: monitoring`.
   - No `ports:` for the API. Metrics bound to the Docker network of the monitoring stack only (set `METRICS_BIND_ADDRESS`, no published port beyond what Prometheus needs).
   - No `WEBHOOK_SECRET`, no `API_KEYS`, `PASS_ENV` left off.
3. Add `.doco-cd.monitoring.yml` (`name: alloy`, `working_dir: alloy`, `reference: deploy`).
4. In `ansible/host_vars/monitoring.yml`, add `doco-cd` to `compose_stacks` and remove `alloy` from it, so only one tool owns alloy. Add `doco-cd/**` to the `includePaths` in `renovate.json`.
5. Apply: `ansible-playbook site.yml --limit monitoring --tags stacks`. Doco-CD starts and its first poll adopts the running `alloy` project (it recreates the alloy container once). Check `docker compose ls`, the Doco-CD log (`polling repository`, `job completed successfully`), and that Loki still receives logs from the monitoring guest.
6. Confirm the second poll is a no-op, then test the loop: a trivial change to `alloy/` on a feature branch, `git push origin <branch>:deploy`, watch it deploy, merge the PR to `main`.
7. Test rollback: `git revert`, push to `deploy`, confirm the previous config returns.
8. Add two Grafana alerts to Discord: `increase(doco_cd_deployment_errors_total[15m]) > 0` and `increase(doco_cd_poll_errors_total[15m]) > 3`, plus a Prometheus scrape job for Doco-CD.
9. Run for four weeks, including at least one Doco-CD upgrade through a Renovate PR. Then decide whether to extend to `rproxy`, `jellyfin`, `paperless`, `matrix`, in that order of risk, and keep `arr` last.

**Effort:** about 2 hours of work, plus the 4 weeks of watching. RAM use was not measured (the project claims tiny CPU and RAM needs).

**Undo:** revert the branch and re-apply with Ansible: remove `doco-cd` from `compose_stacks`, put `alloy` back, run the `stacks` tag on `monitoring`, then `docker compose -p doco-cd down -v` on the guest and delete the `deploy` branch. Nothing else on the guest is touched, and alloy is recreated from the same files it was adopted from. About 10 minutes.

## 7. What needs the owner

- GitHub settings: create and protect the `deploy` branch, confirm 2FA type on the account (the agent has no `gh` and cannot do this).
- A decision on the `deploy` branch workflow (apply by pushing to `deploy`), and on secrets (option A hybrid is assumed).
- Approval to apply the pilot to the lab. Nothing in this document has been applied.
- A decision on whether the second-control-path cost is acceptable at all. If not, skip, and nothing needs undoing.

## 8. Not checked

- Nothing was run. Behaviour is from the documentation of v0.144.0 (2026-12-21); a 0.x tool may differ next week.
- Not verified: remote `include:` of parr with our override, an absolute `env_files:` path to a host `.env`, how Doco-CD maps relative bind mounts on the host (`DATA_HOST_PATH`), whether `reference:` accepts a commit SHA (docs say branch or tag), and Prometheus scrape of the metrics port from another container.
- The Techno Tim article body could not be read through the fetch tool. The open issue list was only sampled (one open bug label: a scheduled job firing twice when two instances share a daemon, [#1901](https://github.com/kimdre/doco-cd/issues/1901); irrelevant to per-guest instances).
- Public repo: this document contains no public IP, external port or router detail, only private LAN guest addresses already used in other docs.

## Pilot status (2026-12-23)

The owner approved the pilot on 2026-12-23 with these changes from section 6:

- **Doco-CD watches `main`.** There is no `deploy` branch. The `deploy` rulesets were removed on 2026-12-23. Wherever sections 2 to 7 say `deploy`, read `main`.
- **Poll interval 15 minutes** (900 s), not 5.
- **Protection of `main`:** pull request required, squash merge only, required signatures, no force push, no deletion. The owner squash-merges, and GitHub signs that commit, so unsigned commits on feature branches are fine.
- **Scope:** only `alloy` on `monitoring` (`.doco-cd.monitoring.yml`). Doco-CD is `doco-cd/docker-compose.yml`, version 0.144.0 pinned with digest, owned by Ansible (`compose_stacks` of `monitoring`), no systemd unit. Metrics are on the monitoring Docker network only (`doco-cd:9120`, Prometheus job `doco-cd`). No published port, no webhook secret, no API key, no token.
- **Alerts** (Grafana, Matrix and Discord): `Doco-CD deployment failed` (`increase(doco_cd_deployment_errors_total[15m]) > 0`) and `Doco-CD cannot poll the repository` (`increase(doco_cd_poll_errors_total[1h]) > 2`, sized for the 15-minute interval). `doco-cd` is also in the `Target down` rule.
- **Applied from the feature branch**, before the merge. Until the merge, `main` has no `.doco-cd.monitoring.yml`: the poll logs `configuration file not found` and deploys nothing, and `alloy` keeps running as Ansible left it. That error does not increase `doco_cd_poll_errors_total`, so no alert fires for it.
- **Handover of alloy:** the `alloy` systemd unit (`docker compose up` in the foreground, `Restart=always`) was disabled and removed on the guest, and alloy was restarted detached with `restart: unless-stopped`. Left in place, the unit would have restarted `compose up` from `/opt/alloy` each time Doco-CD recreated the container.
- **Network:** `doco-cd` joins `monitoring_default`, which the monitoring stack creates. A `docker compose down` of monitoring cannot remove that network while `doco-cd` is attached; Compose warns and carries on.

Verified after the apply: containers up, `doco-cd` healthy, polling `main` works, Prometheus target `doco-cd` up, Grafana provisioning finished without error, alloy still ships logs to Loki.

To verify after the merge: first poll adopts alloy (one recreate), second poll is a no-op, a trivial `alloy/` change deploys, and `git revert` rolls it back.

Undo: remove `doco-cd` from `compose_stacks` and put the `alloy` entry back (with `systemd_unit: alloy`), run `--tags stacks --limit monitoring`, then `docker compose -p doco-cd down -v` on the guest. Remove the `doco-cd` scrape job, the two alerts and the `doco-cd/**` Renovate path.
