# Jellyfin for people outside the LAN (Tailscale node sharing)

Status: applied 2026-12-25. Jellyfin answers over HTTPS on the tailnet name, `https://jellyfin.<tailnet>.ts.net` (tailnet only, not reachable from the internet).

## What it is

The `jellyfin` guest joins a Tailscale network (a "tailnet") as one machine. You share that single machine with chosen people by email. They install Tailscale, accept the share and open Jellyfin over HTTPS on a `*.ts.net` name.

- No public DNS record, no open port on the router, no Funnel (Funnel would be public and is never used here).
- Sharees see only the shared `jellyfin` machine, not the rest of your tailnet or the LAN. No subnet routes, no exit node, no Tailscale SSH, and the guest keeps its own DNS (`--accept-dns=false`).
- The guest publishes Jellyfin with `tailscale serve --bg --https=443 http://127.0.0.1:8096`. Tailscale terminates TLS with a certificate for the `ts.net` name. Jellyfin itself stays on port 8096, as before.
- Jellyfin accounts are separate: **each invited person still needs their own Jellyfin account**, created in Jellyfin's dashboard (Users).
- No auth key is stored anywhere. The first login is interactive.

Files: role `ansible/roles/tailscale`, group `tailscale` in `ansible/inventory/hosts.yml` (only `jellyfin`), play `Tailscale` in `ansible/site.yml` (tag `tailscale`), `dev1: /dev/net/tun` in `ansible/host_vars/jellyfin.yml`.

## Owner steps

1. Create a Tailscale account (free personal plan is enough) and sign in once.
2. Admin console, [DNS](https://login.tailscale.com/admin/dns): enable **MagicDNS** and **HTTPS Certificates**. Without HTTPS certificates `tailscale serve --https` cannot start.
3. Apply on orisa and the guest (the first command adds `/dev/net/tun` to the guest and **reboots it**: Jellyfin is down for about a minute):

   ```bash
   cd ansible
   ansible-playbook site.yml -K --limit orisa,jellyfin --tags lxc,tailscale
   ```

   The play prints a login URL and waits. Open it, sign in and approve the node, then press Enter in the terminal. The play then sets up `tailscale serve`.
4. Admin console, [Machines](https://login.tailscale.com/admin/machines): find `jellyfin`, optionally **Disable key expiry** (otherwise the node needs a new login every 180 days), then **Share** and enter each person's email.
5. Paste the access policy below (Access controls). Add the grant to your existing policy; do not replace the rest.
6. Create a Jellyfin account for each person.

## Access policy

Sharees can then reach only TCP 443 of the machines shared with them (which is only `jellyfin`):

```json
"grants": [
  {
    "src": ["autogroup:shared"],
    "dst": ["*"],
    "ip":  ["tcp:443"]
  }
]
```

`autogroup:shared` is everyone who accepted a share from your tailnet. A share also only exposes the machines you shared, so `dst: *` here only limits ports. The older `acls` syntax works too: `{"action": "accept", "src": ["autogroup:shared"], "dst": ["*:443"]}`. Keep your own rules for yourself (for example `group:admins` to everything), since a policy without them blocks you too.

## What each invited person does

1. Install the Tailscale app (Windows, macOS, Linux, iOS, Android) and sign in with the account they were invited with (any Google, Microsoft, Apple or GitHub login works; the email must match the invitation).
2. Accept the share from the email link, or from the Tailscale app.
3. Keep Tailscale connected and open `https://jellyfin.<tailnet>.ts.net` (the exact name is in the admin console, DNS page, "Tailnet name", and on the machine's page). Log in with the Jellyfin account you created.

## Client limits

Only devices that can run the Tailscale app work: phones, tablets, computers, Android TV and Apple TV (Tailscale is in their app stores), Linux boxes. Samsung (Tizen) and LG (webOS) TV apps cannot run Tailscale, so they cannot reach the server. Workarounds: cast from a phone, use a streaming stick, or share a Tailscale subnet router on the viewer's own network (their setup, not this one).

## Check

On the guest (`ssh gart@192.168.0.22`):

```bash
sudo tailscale status
sudo tailscale serve status
# the guest does not use tailnet DNS (accept-dns=false), so resolve the name by hand:
curl -sI --resolve jellyfin.<tailnet>.ts.net:443:$(tailscale ip -4) https://jellyfin.<tailnet>.ts.net/web/ | head -1
```

## Remove it

1. Admin console, Machines: stop sharing, then delete the `jellyfin` machine.
2. On the guest: `sudo tailscale serve reset && sudo tailscale logout && sudo apt purge tailscale`, then delete `/etc/apt/sources.list.d/tailscale.list` and `/usr/share/keyrings/tailscale-archive-keyring.gpg`.
3. In the repo: remove the `Tailscale` play from `ansible/site.yml`, the `tailscale` group from `ansible/inventory/hosts.yml`, `roles/tailscale`, `dev1` from `host_vars/jellyfin.yml`, and this page. The `dev1` option stays in the live guest config until you run `pct set 122 --delete dev1` on orisa (needs a reboot).

## Notes

- `lxc_guest` normally applies `pct_options` only when creating a guest. It now also adds options that an existing guest lacks (never changes an existing one) and reboots the guest when it added one.
- The role runs `tailscale serve` whenever the serve config has no proxy to Jellyfin, and ends with that HTTPS check (it fails the play if the answer is not 200). If it fails during the play (HTTPS certificates not enabled yet), the play prints a message. Enable them and run the same command again: every step is idempotent.
- Tailscale's own sharing documentation: <https://tailscale.com/kb/1084/sharing>.
