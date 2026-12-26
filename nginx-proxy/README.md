# Nginx Reverse Proxy (Ymir-hosted services)

Reverse proxy, running on **Ymir**, that gives HTTPS `*.kornoglab.fr` hostnames
to services **hosted on Ymir itself** (containers in this repo), using the
wildcard cert from the `acme` container. TLS + WebSocket termination is handled
here; backends are plain HTTP on the LAN.

> **Scope:** this proxies **Ymir-local** services only. Media services
> (`jellyfin`, `sonarr`, `radarr`, `seerr`, `homarr`, qbit, webhook, the Traefik
> dashboard...) are served by **Traefik on heimdall** (`192.168.0.20`) — their
> `*.kornoglab.fr` UniFi DNS records point at heimdall, not here. Do not add
> routes for heimdall services; they'd conflict. (The old `ha.conf` and
> `heimdall.conf` — the latter pointing at the dead `heimdall.becquerel:80` —
> were removed.)

## Ports

On the Synology host, DSM nginx already binds port 443 for QuickConnect, so this
container exposes HTTPS on `${HTTPS_PORT}` (currently **8553** in `.env`). To use
clean `https://<name>.kornoglab.fr` URLs (no port) — e.g. for Homarr embeds or
remote access — forward `443 → 8553` on the UniFi gateway. Otherwise reach
services at `https://<name>.kornoglab.fr:8553`.

## Synology Container Manager gotchas

- **`CERTS_DIR` must be an ABSOLUTE path** in `.env` (e.g.
  `/volume1/data/containers/volumes/acme/certs`). Container Manager does not
  reliably resolve relative bind-mount paths (`../volumes/...`); a relative path
  left `/etc/nginx/certs` empty, so nginx served a fallback cert with subject
  `*` and clients got `certificate subject name '*' does not match`. Absolute
  path fixes it.
- After changing `.env` or a mount, **rebuild the project** in Container Manager
  (Stop → Build/Run) — bind mounts are set at container creation, so an
  `nginx -s reload` is not enough for mount changes. (A reload *is* enough for
  adding/editing a `conf.d/*.conf` route, since those are already mounted.)

## Setup

1. Copy `.env.sample` to `.env` and adjust the certs path and port if needed
2. Start the container:

```bash
docker compose up -d
```

> **Zigbee2MQTT is now served by Traefik** (`rproxy`, `z2m.kornoglab.fr` points to
> `192.168.0.21` since 2026-12-26), so the `z2m` route below is no longer used by
> that name. The `acme` container renews the wildcard certificate into the shared
> certs directory, but nginx only loads it at start: after a renewal run
> `docker compose exec nginx-proxy nginx -s reload`, or the served certificate
> expires. See [`docs/zigbee2mqtt-migration.md`](../docs/zigbee2mqtt-migration.md).

## Adding a new subdomain

1. Add a UniFi Local DNS A record `<name>.kornoglab.fr → 192.168.0.54` (Ymir).
2. Create a `conf.d/<name>.conf` following the pattern in `z2m.conf` (include the
   WebSocket headers if the service needs them — the `$connection_upgrade` map is
   defined in `nginx.conf`).
3. Reload:

```bash
docker compose exec nginx-proxy nginx -s reload
```

## Current routes

| Subdomain | Backend | Notes |
|-----------|---------|-------|
| `z2m.kornoglab.fr` | Zigbee2MQTT (`192.168.0.54:8099`) | Unused since 2026-12-26 (DNS points to Traefik); WebSocket enabled |

## Files

| File | Purpose |
|------|---------|
| `docker-compose.yml` | Service definition |
| `nginx.conf` | Main Nginx config (TLS, WebSocket map) |
| `conf.d/z2m.conf` | Zigbee2MQTT reverse proxy |
| `.env` | Certs path and external port (gitignored) |
| `.env.sample` | Template for `.env` |
