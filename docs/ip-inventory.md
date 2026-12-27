# LAN IP inventory (192.168.0.0/24)

Single list of addresses that are assigned by hand (static, or fixed-IP reservation in UniFi). Check here before picking a new one, and update it in the same commit that uses it.

Network: UniFi "wu tang lan", gateway `192.168.0.1`, usable `.1` to `.254`.
DHCP pool: `192.168.0.200` to `192.168.0.240` (dynamic clients only). Fixed addresses stay below `.200`.

Before taking an address, check it is really free from two machines:
```bash
ping -c1 -W1 192.168.0.<n>
```
and look in the UniFi client list. A device with a hand-set static IP does not appear in the DHCP pool, and some ignore ping.

## Assigned

| IP | Name | Type | How assigned | Notes | Switch port |
|---|---|---|---|---|---|
| `.1` | UniFi Cloud Gateway | gateway, DNS | static | UniFi Local DNS holds the `*.kornoglab.fr` A records | ? |
| `.2` | SLZB-06 (Thread / Bluetooth) | Zigbee/Thread coordinator | UniFi fixed IP | MAC suffix `69:b7` | ? |
| `.10` | SLZB-MR3 | Zigbee coordinator | UniFi fixed IP | MAC suffix `8b:f7`. Used by zigbee2mqtt over TCP | ? |
| `.11` | `orisa2` (old NIC of orisa) | none, offline | UniFi fixed IP | Stale reservation, MAC suffix `91:c9` (UniFi audit 2026-12-18). Candidate for removal | - |
| `.35` | HP528282, HP DeskJet 3520 | printer, Wi-Fi `plop` | UniFi fixed IP | mDNS `HPC8CBB8528282.local`. Back on Wi-Fi 2026-12-27, see [printer/README.md](../printer/README.md) | Wi-Fi |
| `.60` | unnamed client | ? | UniFi fixed IP | Offline at the audit (2026-12-18), identify or remove | ? |
| `.12` | `orisa` | Proxmox VE host | static in `/etc/network/interfaces` + UniFi fixed IP | `orisa.kornoglab.fr`. See [orisa-proxmox-setup.md](orisa-proxmox-setup.md) | rack 7+8 (LACP bond) |
| `.14` | APsystems ECU (monitoring) | solar monitoring, wired | UniFi fixed IP | | ? |
| `.15` | APsystems ECU (monitoring) | solar monitoring, Wi-Fi | UniFi fixed IP | same function as `.14` on its Wi-Fi interface | Wi-Fi |
| `.20` | `heimdall` | Raspberry Pi | UniFi fixed IP | the parr stack and Traefik moved to orisa on 2026-11-17 (its `arr` service is disabled, containers removed, data kept as a rollback copy). `heimdall.kornoglab.fr` still points here. To retire after a few days | rack 9 |
| `.30` | Home Assistant | HA | UniFi fixed IP | `:8123` | ? |
| `.33` | `pachimari` | your desktop | UniFi fixed IP | Gaming PC (RTX 2060, 6 GB) and Ansible controller. Local LLM host: role `llm_stack`, [llm-setup.md](llm-setup.md) | ? |
| `.40` | Philips SmartTV (living room) | TV | UniFi fixed IP | UniFi shows hostname `USWFlexMiniChas`, which is a wrong name set by the TV. It is plugged into port 2 of the USW Flex Mini "salon" | Flex Mini salon 2 |
| `.44` | `drogo` | NAS | UniFi fixed IP | `drogo.kornoglab.fr` | rack 10 |
| `.54` | `ymir` | Synology NAS | UniFi fixed IP | `ymir.kornoglab.fr`. NFS: `data`, `proxmox-backup` | rack 11+12 (LACP bond) |
| `.138` | UniFi UPS 2U | UPS, network UPS (NUT) server | to confirm | Powers orisa, drogo and ymir. drogo and ymir use it as their network UPS server. The Ansible role `nut_client` is prepared (orisa as NUT secondary client, shuts down with the NAS units, Discord alerts) but not applied: orisa reads the UPS only after it is applied, see `orisa-proxmox-setup.md` 7b | rack 16 (FE) |

### IoT network (`192.168.6.0/24`, VLAN 6, SSID `plopIoT`)

The IoT network is split into a fixed block and a DHCP pool (changed 2026-12-21). Gateway `.1`. Fixed IPs are UniFi client reservations. Sub-blocks of the fixed block: `.30` to `.39` for Shelly devices, `.50` to `.59` for ceiling fans.

| Range | Use |
|---|---|
| `.2` to `.99` | Fixed (UniFi reservations only) |
| `.50` to `.59` | Ceiling fans (inside the fixed block) |
| `.100` to `.254` | DHCP pool |

| IP | Name | Type | How assigned | Notes |
|---|---|---|---|---|
| `192.168.6.2` | SLZB-06 (Thread/Bluetooth) | Zigbee/Thread coordinator | UniFi fixed IP | MAC `d4:8a:fc:aa:69:b7`, currently wired on `192.168.0.219`, reservation is not in use |
| `192.168.6.3` | WLED matrice1 | LED controller | UniFi fixed IP | MAC `14:33:5c:6b:6b:d4`, offline |
| `192.168.6.4` | WLED | LED controller | UniFi fixed IP | MAC `00:4b:12:5b:32:90`, offline |
| `192.168.6.7` | stackchan-voice-e1f150 | M5Stack StackChan voice assistant (ESPHome) | UniFi fixed IP | MAC `44:1b:f6:e1:f1:50`. HA reaches it by IP. Set 2026-12-21 |
| `192.168.6.10` | SLZB-MR3 | Zigbee coordinator | UniFi fixed IP | MAC `6c:c8:40:32:8b:f7` |
| `192.168.6.30` | Shelly Pro 3EM | Shelly Pro 3EM (energy meter) | UniFi fixed IP | MAC `3c:e9:0e:6f:66:64`, hostname `shellypro3em400-3ce90e6f6664`. HA Shelly integration host. Moved from `.127` on 2026-12-21 (needed a `Shelly.Reboot` to take the new lease) |
| `192.168.6.31` | shellypstripg4-206ef102ca7c | Shelly Plug/Power Strip Gen4 | UniFi fixed IP | MAC `20:6e:f1:02:ca:7c`. HA Shelly integration uses this IP. Set 2026-12-21 |
| `192.168.6.32` | Shelly strip Garden bedroom | Shelly Plug/Power Strip Gen4 | UniFi fixed IP | MAC `d8:85:ac:e2:4d:d8`, hostname `shellypstripg4-d885ace24dd8`. HA Shelly integration host (reconfigured). Moved from DHCP `.109` on 2026-12-21 |
| `192.168.6.33` | Shelly strip Street bedroom | Shelly Plug/Power Strip Gen4 | UniFi fixed IP | MAC `98:a3:16:7b:19:e4`, hostname `shellypstripg4-98a3167b19e4`. HA Shelly integration host (reconfigured). Moved from DHCP `.234` on 2026-12-21 (needed block/unblock) |
| `192.168.6.50` | Ventilateur salon | Tuya ceiling fan/light (Wi-Fi) | UniFi fixed IP | MAC `80:64:7c:6a:95:fc`, hostname `lwip0`. HA entities (Tuya Local) `fan.living_room_ceiling_fan` and `light.living_room_ceiling_fan`. Set 2026-12-21, for the Tuya Local integration |
| `192.168.6.51` | Ventilateur salle a manger | Tuya ceiling fan/light (Wi-Fi) | UniFi fixed IP | MAC `80:64:7c:6a:78:ed`, hostname `lwip0`. HA entities (Tuya Local) `fan.dining_room_ceiling_fan` and `light.dining_room_ceiling_fan`. Powered by the wall switch `switch.sw_dinning1` in HA, which must stay on for the fan to be reachable. Set 2026-12-21. Next fans: `.52` and up, same steps (reserve in UniFi, block/unblock the client so it takes the new lease) |

HA uses Tuya Local entities (fan/light `.living_room_ceiling_fan`, `.dining_room_ceiling_fan`); old Tuya cloud entities retired from config on 2026-12-21.

Other clients on the IoT network without a reservation (DHCP): Dreame vacuum `00:ae:f7:0d:72:60` (`.86`, cloud only), Zendure `34:cd:b0:8f:7b:70` (`.241`), WLED `f4:65:0b:e5:08:6c` (`.181`). Offline in the old fixed range: Yellowstone `8e:87:a2:93:77:10` (`.23`), WLED `f4:65:0b:e5:cd:48` (`.48`).

"Switch port" names the switch and port(s) as shown in UniFi: `rack` is the 16-port rack switch (section below). `?` means not recorded yet, fill it in when you next look. A bonded device uses two ports and is listed with both.

### UniFi audit, 2026-12-18 (read through the UniFi API)

- **Zigbee coordinators:** UniFi holds the fixed IPs of the SLZB-06 and the SLZB-MR3 on the `192.168.6.x` network (`192.168.6.2` and `192.168.6.10`), not `192.168.0.2` and `192.168.0.10` as listed above. Zigbee2MQTT on Ymir and the planned `zigbee` guest use `192.168.0.10:6638`. **Check on migration day which address the coordinator really answers on** before relying on the config (the audit read reservations, not live traffic).
- **WLED:** two offline reservations on `192.168.6.3` and `192.168.6.4`.
- **Removed:** a stale reservation of an old pachimari NIC (MAC suffix `fd:6d`) on `192.168.0.22`, jellyfin's static address, could have clashed with jellyfin (removed 2026-12-18).
- **DNS:** 21 static records (22 since 2026-12-27: `music` `.21`, Music Assistant on Ymir), all under `kornoglab.fr`. Every web name points to rproxy `.21`; `db` `.26`, `prometheus` and `loki` `.27`, `valkey` `.29`, `orisa` `.12`, `heimdall` `.20`, `drogo` `.44`, `ymir` `.54`. `z2m` points to rproxy `.21` too; its Traefik backend stays on Ymir `.54` until the migration.
- Guests have no UniFi reservation: their addresses are static in the LXC config.

## Guests on orisa

| IP | VMID | Guest | Role | State |
|---|---|---|---|---|
| `.21` | 121 | `rproxy` | Traefik, all `*.kornoglab.fr` A records point here | running |
| `.22` | 122 | `jellyfin` | Jellyfin with iGPU. Also a Tailscale node (shared with invited people, no open port): [tailscale-jellyfin.md](tailscale-jellyfin.md) | running; Tailscale applied 2026-12-25 |
| `.23` | 123 | `arr` | *arr apps, qBittorrent + gluetun, Seerr, Homarr, Calibre-web | running |
| `.24` | 124 | `zigbee` | Zigbee2MQTT only (coordinator SLZB-MR3 `.10:6638` over TCP, broker on Home Assistant `.30`). Runbook: [zigbee2mqtt-migration.md](zigbee2mqtt-migration.md) | defined in Ansible, not created until the migration |
| `.25` | 125 | `auth` | Authelia, see [auth-and-hardening-plan.md](auth-and-hardening-plan.md) and [auth-monitoring-paperless-plan.md](auth-monitoring-paperless-plan.md) | planned, not created |
| `.26` | 126 | `db` | shared PostgreSQL 17 (native, TLS), `db.kornoglab.fr` points here directly (UniFi A record, created). See [orisa-proxmox-setup.md](orisa-proxmox-setup.md) 7c | running |
| `.27` | 127 | `monitoring` | Prometheus, Loki, Grafana in one compose stack. DNS names `prometheus.kornoglab.fr` and `loki.kornoglab.fr` point here directly, `grafana.kornoglab.fr` goes through Traefik. See [monitoring.md](monitoring.md) and [auth-monitoring-paperless-plan.md](auth-monitoring-paperless-plan.md) | running |
| `.28` | 128 | `paperless` | Paperless-ngx (one container). `paperless.kornoglab.fr` goes through Traefik (UniFi A record to `.21`, created 2026-12-18). See [paperless.md](paperless.md) | running |
| `.29` | 129 | `valkey` | shared Valkey (native Debian package), broker for Paperless. `valkey.kornoglab.fr` points here directly (UniFi A record, created 2026-12-18), port 6379, no TLS. See [paperless.md](paperless.md) | running |
| `.31` | 131 | `matrix` | Tuwunel + Element Web (Docker). `chat.kornoglab.fr` (Element UI and API) and `element.kornoglab.fr` (redirect to chat) go through Traefik (UniFi A records to `.21`). See [matrix.md](matrix.md) | planned, not created |
| `.32` | 132 | `mealie` | Mealie recipe manager (one container, Docker), database on `db`. `recipes.kornoglab.fr` goes through Traefik (UniFi A record to `.21`), LAN and VPN only. Checked free in UniFi (no client, no reservation) and by ping on 2026-12-22. See [mealie.md](mealie.md) | planned, not created |
| `.34` | 134 | `knit` | Knitting Library (`knitting-library.kornoglab.fr`) and Yarnl (`yarnl.kornoglab.fr`), two Docker stacks under evaluation, LAN and VPN only through Traefik (UniFi A records to `.21`). Yarnl's database is on `db`. `.33` is pachimari, so `.34` was used; checked free in UniFi (no client, no reservation) and by ping on 2026-12-24. See [knitting-eval.md](knitting-eval.md) | running |

Guests have no switch port of their own: they are bridged behind orisa's bond (rack ports 7+8), so UniFi shows one of their MACs on those ports.

Convention: guest VMID = `1` + last octet (`.21` is VMID `121`). Guests use static addresses set in their LXC network config.

## Rack switch ports (as seen in UniFi, 2026-11-18)

UniFi switch with 16 RJ45 ports and 2 SFP (model and name to fill in).

| Port | Device | IP | Link | Notes |
|---|---|---|---|---|
| 4 | U6 Mesh (access point) | ? | GbE, PoE+ | |
| **7 + 8** | **orisa** | `.12` (guests `.21` to `.23` behind it) | **LACP aggregate**, 2 x GbE | host `bond0`, mode `802.3ad`, hash `layer2+3`, set up 2026-11-18. `nic1` is on port 7 and `nic0` on port 8 (derived from the link state before the bond, not confirmed by unplugging). UniFi shows a guest's MAC on these ports, not the host's |
| 9 | heimdall | `.20` | GbE | |
| 10 | drogo | `.44` | GbE | |
| **11 + 12** | **ymir** | `.54` | **LACP aggregate**, 2 x GbE | Synology bond |
| 13 | uplink to the USW-Lite-8-PoE (its port 7) | | GbE | the only way out of this switch, see below |
| 14 | Garage (camera) | ? | GbE | |
| 16 | UPS 2U | ? | FE (100 Mb/s) | |

Seen unused: ports 1, 2, 3, 5, 6, 15, and the two SFP ports.

How to read this:
- **Bonded links use two ports on purpose.** Aggregate both in UniFi (Port Manager, Aggregate) and bond the device at the same time. For a Linux host, bond the host first, then aggregate on the switch, never the other way round (the guide, section 4b, has the procedure and the reason).
- **The aggregate only helps traffic that stays inside this switch.** Orisa, Ymir, drogo and heimdall are all on it. Anything between them and a device elsewhere on the LAN (the gateway, other switches, Wi-Fi) goes through the single 1 Gb/s uplink on port 13.
- When a port or cable changes, update this table in the same commit.

Other switches: USW Flex Mini "salon" (TV on port 2), USW Flex Mini in the office (powered off since the move), USW-Lite-8-PoE (uplink side of port 13). Their ports are not recorded yet.

## Seen but dynamic or other subnets

| IP | What | Notes |
|---|---|---|
| `192.168.0.206` | USW Flex Mini (office switch) | in the DHCP pool. Powered off since orisa moved to the rack, so UniFi still shows orisa on its port 5 until that record ages out. Separate device from `.40` (that one is the TV) |
| `192.168.20.2` | other subnet, allowed in Ymir's `data` NFS export | to document |

All entries in "Assigned" are UniFi fixed IPs, confirmed by the owner. `192.168.20.2` and the name of the `.206` switch are still to document.
