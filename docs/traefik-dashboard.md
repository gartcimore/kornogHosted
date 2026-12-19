# Traefik dashboard

`https://traefik.kornoglab.fr` shows Traefik's routers, services and middlewares. Applied 2026-12-19.

## How it is protected

| Layer | Where | What |
|---|---|---|
| Route | `rproxy/traefik/dynamic/routes-traefik.yml` | router `traefik-dashboard` on `websecure` (wildcard certificate), service `api@internal` |
| `lan-only` | same file | `ipAllowList` `192.168.0.0/24`. Checked first |
| `traefik-auth` | same file | `basicAuth`, bcrypt `usersFile: /etc/traefik/auth/users` |
| Dashboard flag | `rproxy/docker-compose.yml` | `--api.dashboard=true`. `--api.insecure` is never set, so there is no unauthenticated port 8080 |
| DNS | UniFi | A record `traefik.kornoglab.fr` to `192.168.0.21` |

No other VLAN is allowed. If a client on another network needs it, add its range to `lan-only`.

## Log in

User `gart`. The password is in `traefik-dashboard/dashboard.secrets.env` (plaintext, git-ignored, in your clone after `git secret reveal`). Never in the repo in clear: the committed copies are `traefik-dashboard/dashboard.secrets.env.secret` and `traefik-dashboard/users.secret` (git-secret). On the guest the hash is `/opt/rproxy/auth/users` (mode 600), mounted read-only into the container.

## Rotate the password

```bash
git secret reveal
traefik-dashboard/make-secrets.sh --rotate   # new random password and new bcrypt hash, nothing printed
git secret hide -m
git add traefik-dashboard/*.secret && git commit
cd ansible && ansible-playbook site.yml --limit rproxy --tags stacks
ssh rproxy docker restart traefik            # the new users file does not change the compose file, so restart
```

The script needs `htpasswd`, python3 `bcrypt`, or docker/podman (throwaway `httpd` container).

## Monitoring and Homarr

- Blackbox does not probe this name: the module `http_2xx` does not accept 401 and the page needs a login. The Traefik metrics target and the `traefik` alerts already cover Traefik itself.
- Homarr's `traefik` app (board KornogLab) opens `https://traefik.kornoglab.fr` in a new tab. Its ping URL is `http://192.168.0.21:8082/metrics` (metrics entrypoint, no login, answers 200), because a ping of the dashboard would get 401. The tile's own "ping" switch (`pingEnabled`) is off, unlike the other tiles: turn it on in Homarr's board edit mode to see the status dot.

## Phase 2: Authelia

When Authelia exists ([auth-monitoring-paperless-plan.md](auth-monitoring-paperless-plan.md), Part 1), in `routes-traefik.yml` replace `traefik-auth` by `authelia@file` in the router (keep `lan-only`), delete the `traefik-auth` middleware, then remove `traefik-dashboard/`, its mount, its `files:` entry in `ansible/host_vars/rproxy.yml` and the git-secret entries.
