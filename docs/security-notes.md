# Security notes

## Sonarr and Radarr API keys (rotated 2026-12-21)

The keys leaked through Traefik access logs: Homarr calls the arr apps through Traefik with `?apikey=` in the URL. They are not stored in this repo. They live in the apps' own data on the `arr` guest (`/docker/appdata`).

| Consumer | Where the key is stored | How to change it |
|---|---|---|
| Sonarr / Radarr | `/docker/appdata/<app>/config.xml` (`<ApiKey>`) | Edit the file, `docker restart <app>` (or Settings > General in the UI) |
| Prowlarr | Settings > Apps (Sonarr, Radarr), in `prowlarr.db` | UI, or `PUT /api/v1/applications/<id>` with the new `apiKey` field |
| Bazarr | `/docker/appdata/bazarr/config/config.yaml` (`sonarr:` and `radarr:` sections, `apikey`) | Edit, `docker restart bazarr` |
| Seerr | `/docker/appdata/seerr/settings.json` (`sonarr[]`, `radarr[]`, `apiKey`) | Settings > Services in the UI, or edit and restart |
| Homarr | integrations Sonarr and Radarr, secret `apiKey` in `/docker/appdata/homarr/db/db.sqlite` (AES-256-CBC with `SECRET_ENCRYPTION_KEY`, format `<cipher hex>.<iv hex>`) | Edit the integration in the Homarr UI. The MCP has no update tool |
| Home Assistant (192.168.0.30) | `sonarr_api_key` and `radarr_api_key` in `/config/secrets.yaml`, used as `X-Api-Key` by `rest_command.sonarr_queue` / `radarr_queue` (`configuration.yaml`), which the morning briefing script calls | Edit `secrets.yaml` (needs sudo), then call `rest_command.reload` |

Not consumers: Jellyfin, Lidarr, monitoring (Prometheus only probes the public URLs without a key).

To rotate: generate `openssl rand -hex 16`, replace the old value in every row above, restart, then check that the old key returns 401 on `/<app>/api/v3/system/status`, Prowlarr's app test is green, and the Homarr widgets show data.

## Traefik access logs

Routers `sonarr`, `radarr`, `prowlarr`, `bazarr` and `lidarr` in `rproxy/traefik/dynamic/routes-arr.yml` set `observability.accessLogs: false`, so a client that sends `?apikey=` never writes it to the log (Traefik 3.7). Any new router whose clients pass secrets in the URL needs the same. Headers are not logged by default. Loki (monitoring guest) keeps logs shipped by Alloy before this change, which contain the old, now invalid, keys.

## Paperless database password (rotated 2026-12-21)

Stored in `postgres/db-passwords.env` (`PG_PASSWORD_PAPERLESS`) and `paperless/.env` (`PAPERLESS_DBPASS`), both git-secret files. Both must hold the same value. Rotate: change both, `git secret hide`, then

```bash
ansible-playbook site.yml --limit db --tags postgres
ansible-playbook site.yml --limit paperless --tags stacks
```

The postgres role changes the role password, the stack deploy restarts Paperless with the new `.env`. Check that the old password is rejected and `docker logs paperless` shows no `OperationalError`.

## Security review (2026-12-21)

Full review against the homelab-security-when-not-if checklist, with the phased plan: [security-review-2026-12.md](security-review-2026-12.md). First-hour plan for a suspected compromise: [incident-response.md](incident-response.md).

## Automatic security updates (2026-12-21)

Role `unattended_upgrades` (`ansible-playbook site.yml --limit <host> --tags updates`) installs `unattended-upgrades` and allows only the Debian-Security origin, with no automatic reboot. Third-party repositories (Docker) are never upgraded unattended, because a Docker upgrade restarts every container. Applied on all guests; orisa is open (needs `-K`). Check: `unattended-upgrade --dry-run -v` and `/var/log/unattended-upgrades/`. Undo: delete `/etc/apt/apt.conf.d/20auto-upgrades` and `52-kornoglab-unattended.conf`.

## Image pinning

Images in the stacks deployed by Ansible are pinned to the version that was running on 2026-12-21, so a redeploy cannot pull a different release:

- `rproxy`: `traefik:v3.7.19@sha256:b7b1b31e6440…` (the digest is the running image; the `v3.7.19` tag on Docker Hub has since been rebuilt, so the digest is what keeps it identical).
- `jellyfin`: `lscr.io/linuxserver/jellyfin:12.4ubu2604-ls59`.

Not pinned: the `arr` stack (`/opt/parr`, owned by heimdall, not in this repo), and stacks that no Ansible guest deploys today (`acme` on Ymir, `core-keeper`, `infisical`, `it-tools`, `librespeed`, `nginx-proxy`, `speedtest-tracker`, `zigbee2mqtt`). Pin each one from the running container when it is deployed.

Bump: change the tag (and drop or update the digest), then `ansible-playbook site.yml --limit <guest> --tags stacks`.

## GitHub repository rules

Two rulesets live in `.github/rulesets/` as importable JSON. GitHub does not read them from the repo, so import them once in the UI. Schema: [GitHub REST API, repository rules](https://docs.github.com/en/rest/repos/rules) (the import format is the create-ruleset body).

- `main.json`: on the default branch, blocks deletion and force pushes, and requires changes to arrive through a pull request. Required approvals are 0 because the repo has one owner and GitHub does not let an author approve their own PR. Merge and squash are allowed. No bypass actors, no required status checks (there is no CI yet).
- `deploy-owner-only.json` and `deploy-signed.json`: two rulesets for the `deploy` branch planned for a Doco-CD pilot (it may not exist yet). They are split on purpose: a bypass actor skips every rule of its ruleset, so one ruleset with an admin bypass would also let the owner (or anything acting as the owner) push unsigned commits and force push.
  - `deploy-owner-only.json`: restricts creation, update and deletion of `deploy` to the bypass list. The only bypass actor is `RepositoryRole` `actor_id` 5, the Repository admin role ("only the owner" on a personal repo; confirmed in the UI on 2026-12-21).
  - `deploy-signed.json`: blocks force pushes and requires signed commits, with no bypass, so it applies to the owner too. GitHub applies the rules of every ruleset that targets a branch, and a bypass in one ruleset does not cancel another.

Import: Settings > Rules > Rulesets > New ruleset > Import a ruleset, choose the file, review, then Create.

Verify:
1. A direct `git push origin HEAD:main` must be refused (`GH013: Repository rule violations`).
2. A PR from a feature branch can be merged with 0 approvals.
3. Once `deploy` exists, an unsigned commit pushed to it is refused, and a signed push by the owner succeeds.

Limits: GitHub web-UI merges are signed by GitHub, so they satisfy `required_signatures`. Anything that acts with the owner's session or token counts as the owner and can update `deploy`, but still needs signed commits and cannot force push. The rules protect against mistakes and other accounts, not against compromise of the owner's GitHub account. The owner bypass on `deploy-owner-only` is "always", so owner pushes do not need a PR.
