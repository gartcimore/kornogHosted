# kornogHosted

Infrastructure as code for the kornoglab homelab: Ansible that builds the Proxmox host orisa and its LXC guests, and the Docker Compose stacks that run in them. What runs where, the DNS records and the day-to-day notes are in [docs/homelab.md](docs/homelab.md).

## Layout

| Path | What it holds |
|------|---------------|
| [ansible/](ansible/) | Playbook and roles: orisa, guest creation, Docker, native PostgreSQL and Valkey, node exporters, alerts, stacks on Ymir. Start with [ansible/README.md](ansible/README.md) |
| [rproxy/](rproxy/) | Traefik on the `rproxy` guest. Routes are files in `rproxy/traefik/dynamic/` |
| [monitoring/](monitoring/), [alloy/](alloy/) | Prometheus, Loki, Grafana, exporters and the log agent |
| [paperless/](paperless/), [valkey/](valkey/), [postgres/](postgres/) | Paperless-ngx and the shared Valkey and PostgreSQL secrets and samples |
| [mealie/](mealie/) | Mealie recipe manager, see [docs/mealie.md](docs/mealie.md) |
| [knitting-library/](knitting-library/), [yarnl/](yarnl/) | Two knitting apps under evaluation, see [docs/knitting-eval.md](docs/knitting-eval.md) |
| [matrix/](matrix/) | Matrix chat stack (Tuwunel + Element Web), see [docs/matrix.md](docs/matrix.md) |
| [arr/](arr/), [jellyfin/](jellyfin/) | Media stacks |
| [acme/](acme/) | Let's Encrypt wildcard certificate via acme.sh + OVH DNS-01 (runs on Ymir) |
| [zigbee2mqtt/](zigbee2mqtt/) | Zigbee2MQTT for the `zigbee` guest, see [docs/zigbee2mqtt-migration.md](docs/zigbee2mqtt-migration.md) |
| [traefik-dashboard/](traefik-dashboard/), [nut/](nut/), [postfix/](postfix/) | Secrets for the Traefik dashboard login, UPS alerts and the mail relay |
| [core-keeper/](core-keeper/), [it-tools/](it-tools/), [librespeed/](librespeed/), [speedtest-tracker/](speedtest-tracker/) | Small standalone stacks |
| [dnsmasq/](dnsmasq/), [nginx-proxy/](nginx-proxy/), [infisical/](infisical/) | Not deployed or superseded, kept for reference |
| [docs/llm-setup.md](docs/llm-setup.md) | Local LLM on pachimari (Qwen3 8B on Ollama behind Open WebUI, started on demand with `llm-switch`), Ansible role `llm_stack`, opt-in; `ai.kornoglab.fr` once the route is live |
| [docs/](docs/) | Homelab description, runbooks and plans (index below) |

## Getting started

```bash
git clone git@github.com:gartcimore/kornogHosted.git && cd kornogHosted
git secret reveal      # decrypt the secrets (YubiKey plugged in)
```

Then deploy with Ansible from the workstation, as described in [ansible/README.md](ansible/README.md). For example, to redeploy the Traefik stack:

```bash
cd ansible && ansible-playbook site.yml --limit rproxy --tags stacks
```

### Standalone stacks (Ymir and old Docker setup)

`init-volumes.sh` creates a git-ignored `volumes/` tree next to the clone for the stacks that run from a plain `docker compose up` (`acme`, `core-keeper`, `librespeed`, `speedtest-tracker`, and the old Docker versions of `postgres`, `valkey` and `zigbee2mqtt`). Their `.env.sample` files point at `../volumes/<stack>`. The Ansible guests do not use it, and on Ymir the `ymir_stack` role sets the paths under `/volume1/data/containers/volumes` itself.

## Adding a service with a hostname

1. Add a router and service to a file in `rproxy/traefik/dynamic/` (the file provider does not expand variables, write the domain out).
2. Deploy it: `cd ansible && ansible-playbook site.yml --limit rproxy --tags stacks`.
3. Add a UniFi A record `<service>.kornoglab.fr` → `192.168.0.21`.

Details and the current records are in [docs/homelab.md](docs/homelab.md#local-dns-for-kornoglabfr-unifi).

## Secrets management (git-secret)

Secrets (`.env`, `*.secrets.env`) are encrypted with [git-secret](https://git-secret.io/) using GPG keys. The plaintext files are gitignored; only the `.secret` encrypted versions are committed.

### Reveal secrets (after cloning or pulling)

```bash
git secret reveal
```

This decrypts all `.secret` files back to their plaintext versions. Requires your GPG key (YubiKey must be plugged in).

### Encrypt after editing a secret

```bash
git secret hide
git add -A
git commit -m "update secrets"
```

### Add a new secret file

```bash
git secret add path/to/file.env
git secret hide
git add -A
git commit -m "add new secret"
```

### Add a new team member

```bash
gpg --import their-public-key.gpg
git secret tell their@email.com
git secret hide
git add -A
git commit -m "re-encrypt secrets for new member"
```

## Contributing

`main` is protected: changes go on a branch and are merged through a pull request.

## Docs

| Document | About |
|----------|-------|
| [homelab.md](docs/homelab.md) | Machines, guests, DNS, NFS, Synology notes, Homarr MCP |
| [ip-inventory.md](docs/ip-inventory.md) | LAN address inventory |
| [llm-setup.md](docs/llm-setup.md) | Local LLM on pachimari (`llm_stack`, `llm-switch on/off`) |
| [orisa-proxmox-setup.md](docs/orisa-proxmox-setup.md) | Proxmox host setup guide |
| [monitoring.md](docs/monitoring.md) | Monitoring stack |
| [matrix.md](docs/matrix.md) | Matrix chat (Tuwunel + Element Web, LAN only): runbook, files written, applied 2026-12-25 |
| [tailscale-jellyfin.md](docs/tailscale-jellyfin.md) | Jellyfin shared outside the LAN with Tailscale node sharing: owner steps, access policy, removal, applied 2026-12-25 |
| [mealie.md](docs/mealie.md) | Mealie recipe manager (LAN and VPN only): plan, owner steps, rollback, applied 2026-12-25 |
| [knitting-eval.md](docs/knitting-eval.md) | Knitting Library and Yarnl side by side: where, how to remove the loser |
| [paperless.md](docs/paperless.md) | Paperless-ngx and Valkey runbook |
| [traefik-dashboard.md](docs/traefik-dashboard.md) | Traefik dashboard behind basic auth |
| [ymir-backup.md](docs/ymir-backup.md) | Ymir USB backup and restore |
| [zigbee2mqtt-migration.md](docs/zigbee2mqtt-migration.md) | Zigbee2MQTT migration |
| [arr-guest-plan.md](docs/arr-guest-plan.md), [auth-and-hardening-plan.md](docs/auth-and-hardening-plan.md), [auth-monitoring-paperless-plan.md](docs/auth-monitoring-paperless-plan.md), [valkey-infisical-plan.md](docs/valkey-infisical-plan.md), [potential-services.md](docs/potential-services.md) | Plans |
