# Potential services

Status: **candidates, nothing decided or built.** Written 2026-11-25. Each service is rated for feasibility against the hardware we have, so we can choose what to host and where.

Feasibility legend: **High** (fits easily), **Medium** (fits, but needs a decision or uses a good share of the headroom), **Low** (poor fit today, or little value for the cost).

RAM and disk figures per service are rough estimates from typical usage, not measurements. Verify when a service is actually deployed.

## Available resources

Measured over SSH on 2026-11-25.

| Host | Hardware | Measured state | Headroom |
|---|---|---|---|
| `orisa` (Proxmox, `.12`) | Ryzen 5 6600H, 6 cores / 12 threads, 16 GB RAM (12.7 GB visible to the host, the iGPU takes the rest), 512 GB NVMe | 4.0 GB used, 8.7 GB available, load about 0.4, root 94 GB with 83 GB free | About 8 GB RAM and plenty of CPU. Guests already allocated: rproxy 0.5 GB, jellyfin 4 GB, arr 6 GB, db 2 GB. Disk is the 512 GB NVMe (guest disks and local backups only) |
| `ymir` (Synology DS423+, `.54`) | Celeron J4125 (4 cores, 2.0 GHz, no AVX), 17.8 GB RAM, 11 TB volume | 1.3 GB used, 14.7 GB available, load about 0.5, 5.5 TB free. Docker is installed (Container Manager) and already hosts at least Core Keeper | Large RAM headroom, weak CPU, spinning disks. Good for storage and light containers. Poor for CPU-heavy or database-heavy work |
| `drogo` (second Synology, `.44`) | Model and specs not recorded | Not checked | Unknown. Treated as storage only |
| `pachimari` (desktop, `.33`) | Desktop and gaming PC with a GPU (model not recorded) | Not checked | Not always on, so it cannot be a dependency of anything that must be available. Usable for opportunistic local AI only |

Existing shared pieces that new services can reuse: `rproxy` (Traefik, wildcard certificate), `db` (PostgreSQL 17, TLS, nightly dumps to Ymir), a planned `auth` guest (Authelia), a planned `services` guest (valkey and others), Discord notifications, Ansible guest definitions, vzdump backups to Ymir.

Constraints that shape placement:
- Orisa has one NVMe and no redundancy. Bulky data (photos, documents, logs) belongs on Ymir.
- The J4125 has no AVX instructions. Some software refuses to start without them (Immich's vector extension is the usual example, check before choosing Ymir for it).
- Databases on Ymir's spinning disks are slow. Prefer the `db` guest on NVMe.
- 8 GB of free RAM on orisa has to cover everything below that runs there, so the total matters more than any single service.

## Ranking

Sorted by feasibility, then by value. "Where" is a suggestion.

| # | Service | Purpose | Est. RAM | Dependencies | Where | Feasibility | Notes |
|---|---|---|---|---|---|---|---|
| 1 | Authelia | SSO, forward-auth, 2FA | 100-150 MB | `db` (role already prepared), rproxy | orisa, `auth` LXC (planned) | **High** | Already planned in [auth-and-hardening-plan.md](auth-and-hardening-plan.md). Do this first, other services can use it |
| 2 | Adminer | Database web UI | 30-60 MB | `db` | orisa, `services` | **High** | Put behind Authelia. Never expose directly |
| 3 | Audiobookshelf | Audiobooks and podcasts | 150-300 MB | none (SQLite) | Ymir (data is local) or the `arr` guest | **High** | Audio files already live on Ymir. Check whether Calibre-web already covers part of the need |
| 4 | n8n | Workflow automation | 300-500 MB | SQLite, or `db` | orisa, `services` | **High** | Be careful with what it can reach (Proxmox API, Docker). Use scoped tokens |
| 5 | Grafana + Prometheus + Loki (+ Alloy, exporters) | Metrics and central logs | 1.2-2 GB total | NVMe or Ymir for storage | orisa, new `monitoring` LXC | **Medium to High** | Good value, and the hardening plan already lists monitoring. Loki and Prometheus retention decides disk use, set short retention (for example 15 days) at first. Prometheus on NFS is a bad idea, keep it on NVMe |
| 6 | Paperless-ngx + Gotenberg (+ Tika optional) | Document archive, OCR | 1.5-2.5 GB, OCR bursts CPU | `db`, valkey (already in the repo), documents on Ymir | orisa LXC | **Medium to High** | Gotenberg is only needed for Office and email files. Tika is optional. OCR is CPU-heavy at import time, which orisa handles fine |
| 7 | Immich | Photo library | Server 0.5-1 GB, machine learning 1.5-3 GB | Postgres with vector extension, valkey | orisa, own LXC, originals on Ymir | **Medium** | The biggest decision on the list. Machine learning is the heavy part and can be limited or turned off. The shared `db` guest would need the vector extension (couples it to Immich), so a separate database inside the Immich guest may be cleaner. Do not put it on Ymir (no AVX, slow disks) until checked |
| 8 | Sure (finance) | Budgeting | 0.8-1.5 GB (Rails) | Postgres, valkey | orisa | **Medium** | Heavy for what it does. Try it before committing, and make sure there is an export path. Holds sensitive data, so it should sit behind Authelia and be in the backup scope |
| 9 | Synapse + Element | Matrix chat | 0.5-1 GB, grows with federation | `db` | orisa | **Medium** | Real value only if other people use it. Federation means a public endpoint and ongoing exposure. If it stays private, consider Tuwunel or Conduit (much lighter) |
| 10 | Pocket ID | Passkey OIDC provider | 50 MB | SQLite | orisa | **Medium** | Overlaps with Authelia, which can already act as an OIDC provider. Pick one unless there is a reason |
| 11 | Databasus | Database backups with a UI | 150-300 MB | `db` | orisa, `services` | **Low** (now) | The `db` guest already does nightly dumps with a restore test and Discord alerts. Worth revisiting if you want a UI, multiple engines, or off-site targets |
| 12 | Open WebUI | Chat front end for models | 0.5-1 GB | An Ollama or API backend | orisa | **Medium** | Cheap on its own. The backend decides usefulness (see next row) |
| 13 | Ollama | Local model serving | 6-10 GB for 7B-8B models on CPU | none | pachimari when it is on (it has a GPU) | **Low** on orisa, **Medium** on pachimari | The 6600H would need most of orisa's free RAM and generate slowly, and the Radeon 660M has weak ROCm support. The GPU is on `pachimari`, which is a desktop that is often off. Run Ollama there and let Open WebUI on orisa treat it as an optional backend that may be offline. For always-on use, a small CPU model on orisa or an external API is the fallback |
| 14 | Authentik | Full identity provider | 1.5-2 GB, several containers, Postgres | `db` | orisa | **Low** | Comparison already made in the hardening plan: more capable than needed and heavy on a shared 16 GB host. Authelia covers the current need |
| 15 | Komodo | Multi-host container management | 200-400 MB (Core plus database) | Mongo or FerretDB, or Postgres in recent versions (verify) | orisa | **Low** (now) | Useful with several Docker hosts. Today there is orisa (managed with Ansible and systemd units) and Ymir. Revisit when the number of hosts grows |

## Selected

Chosen 2026-11-25: Authelia (in front of Traefik only), the Grafana, Prometheus and Loki stack, and Paperless-ngx with Gotenberg. Plan: [auth-monitoring-paperless-plan.md](auth-monitoring-paperless-plan.md).

## Suggested order

1. Authelia (already planned), then Adminer behind it.
2. Monitoring stack: it tells us what the next services really cost.
3. Paperless-ngx with Gotenberg.
4. Audiobookshelf and n8n (small).
5. Immich, after deciding how to handle the database and the machine-learning container.
6. Sure and Matrix only if there is a clear user for them.
7. Local AI: Open WebUI on orisa with Ollama on the desktop.

## RAM budget on orisa (estimate)

| Item | Estimate |
|---|---|
| Free today | about 8 GB |
| Authelia + Adminer | 0.2 GB |
| Monitoring | 1.5 GB |
| Paperless + Gotenberg | 2 GB |
| Audiobookshelf + n8n | 0.7 GB |
| Subtotal | about 4.4 GB |
| Immich (with machine learning) | 2-4 GB |
| Total with Immich | 6.4-8.4 GB, which is the limit |

Conclusion: everything except Immich, Sure, Matrix and local AI fits comfortably. Adding Immich alongside the rest leaves almost no spare RAM on orisa. Options are to limit Immich's machine learning, move lighter services (Audiobookshelf, n8n) to Ymir, or add RAM to orisa (check what the Chuwi UBox supports).

## Open questions

- What are the specs of `drogo`, and can it run containers?
- Does the J4125 in Ymir run the Immich vector extension? (Matters only if Immich goes on Ymir.)
- Which GPU is in `pachimari` (VRAM decides which models fit)? It is not always on, so local AI would be a best-effort service.
- Will anyone besides you use Matrix, Immich or Sure? That decides whether they are worth the exposure and upkeep.
- Which services should be reachable from outside the LAN? None are today.
- Pocket ID or Authelia as the identity provider: see the comparison below.

## Identity provider: Authelia or Pocket ID

Authelia and Pocket ID solve different problems, which is why the choice is not obvious.

| | Authelia | Pocket ID |
|---|---|---|
| What it is | Authentication portal in front of the reverse proxy (forward-auth), plus an OpenID Connect provider | OpenID Connect provider only |
| Protects apps with no login support (the *arr apps, Traefik dashboard) | **Yes**, through a Traefik ForwardAuth middleware. Rules per domain, path, user or group | **No.** It needs an extra component (for example oauth2-proxy or Tinyauth) in front of those apps |
| Protects apps that support OIDC (Proxmox, Immich, Paperless, Grafana, Audiobookshelf, Open WebUI, Homarr) | Yes | Yes |
| Login methods | Password plus second factor (TOTP, WebAuthn, Duo), passkeys in recent versions | Passkeys only, no passwords |
| Setup | YAML configuration file, users in a file or LDAP, OIDC clients declared in the file. Applied by editing and restarting | Web UI for users, groups and OIDC clients. Simple to set up |
| User management | No admin UI. Users live in a file (or LDAP), passwords are hashed by a CLI command | Admin UI, one-time login links, user groups, optional LDAP sync |
| Resources | About 100-150 MB, SQLite or Postgres (the `authelia` role on `db` is already prepared). Valkey only if running several instances | About 50 MB, SQLite (Postgres is supported in recent versions) |
| Fit with this setup | Already planned (`auth` guest, `.25`, [auth-and-hardening-plan.md](auth-and-hardening-plan.md)). Fits secrets handling with git-secret and the Ansible approach, since configuration is a file | Would be a second service next to Authelia, or a replacement that leaves the *arr UIs unprotected |
| Main risk | Fails closed: when `auth` is down, protected UIs are unreachable (the plan keeps a firewall rule from the desktop as a way in). Config mistakes are easy to make in YAML | Passkey-only login. Losing the only passkey locks you out unless you registered several or kept a recovery path. Needs a secure context (HTTPS hostname), which you have |

Reading for this homelab:
- Authelia covers both needs (forward-auth for the *arr UIs and OIDC for the apps that support it). Pocket ID covers only the second one.
- Pocket ID's advantage is the admin UI and the simplicity of user and client management. That matters if several people use the services. With one or two users, a YAML file is fine.
- Running both is possible, but then there are two identity systems, two places to manage users, and two things that can lock you out.
- The Proxmox login is separate in either case. Keep `root@pam` as the way back in.

Recommendation: Authelia alone, as already planned. Revisit Pocket ID only if you add many users or want a UI for managing them, and then think about replacing Authelia's OIDC part with it while keeping Authelia for forward-auth.

These points come from the products' documentation as I know it and from the comparisons already linked in the hardening plan. Version-specific details (passkey support in Authelia, Postgres in Pocket ID) are worth checking against the current docs before deployment.
