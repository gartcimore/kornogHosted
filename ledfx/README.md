# LedFx

[LedFx](https://www.ledfx.app) makes the WLED lights follow the music that [Music Assistant](../music-assistant/README.md) (MA) plays.

**Where it runs:** Ymir (`192.168.0.54`), next to MA, deployed by the `ymir_stack` role (`ansible/host_vars/ymir.yml`, tag `ymir`) to `/volume1/docker/ledfx`.
**Web UI:** `http://192.168.0.54:8888` and `https://ledfx.kornoglab.fr` through Traefik (`rproxy/traefik/dynamic/routes-ledfx.yml`, `lan-vpn`). UniFi local DNS record `ledfx.kornoglab.fr` -> rproxy.

## Design

| Item | Choice |
|---|---|
| Network | `network_mode: host`. Ports: `8888` UI. Frames go to WLED as DDP (UDP 4048) |
| Audio | none locally. LedFx joins MA as a **Sendspin** player and hears the stream over the network. `LEDFX_SENDSPIN_ONLY=1` |
| Config | `LEDFX_DATA_DIR` = `/volume1/data/containers/volumes/ledfx`, written by uid 1000 inside the image, so the folder must be writable by it (`chmod 777`, `gart` cannot `chown` on DSM) |
| Image | tag + digest, bumped by Renovate |

`allowed_hosts` in LedFx's config must list `ledfx.kornoglab.fr`, or the proxied UI answers 403 ("Host not allowed"). It lives in the config volume, not in this repo: `curl -X PUT http://192.168.0.54:8888/api/config -H 'Content-Type: application/json' -d '{"allowed_hosts":["ledfx.kornoglab.fr"]}'`.

## Patch (LedFx 2.2.1 clock bug)

`sendspin_stream.py` is bind-mounted read-only over LedFx's `sendspin/stream.py`. In 2.2.1 the Sendspin audio is compared with the wrong clock, so every chunk is dropped as late and the lights stay black. The file explains it and names the upstream fix (LedFx main, `43626476f3eb`). Delete the file and the mount line in `docker-compose.yml` when an image newer than 2.2.1 contains the fix. It is copied next to the compose file by `ymir_stack` (`files` in `ansible/host_vars/ymir.yml`).

## State configured through the API (kept in the config volume)

- Sendspin server `music-assistant`: `ws://192.168.0.54:8927/sendspin`, chosen as the audio input (`PUT /api/audio/devices {"audio_device": 2}`, the index of `SENDSPIN: music-assistant`).
- Device `wled-e5086c` (WLED, 300 LEDs, RGBW, sync mode DDP) at its IoT address. Reached from Ymir across the VLANs (HTTP and DDP).

## WLED side (read, not changed)

Each WLED needs Config > Sync Interfaces > Realtime: *Receive UDP realtime* on, and *Use main segment only* off. `wled-e5086c` already has both (`json/cfg` `if.live`: `en` true, `mso` false). Other WLEDs known to UniFi (`wled-matrice1`, `wled-WLED`, `wled-e5cd48`) were offline on 2026-12-27: add them in LedFx > Devices when they are back.

## First use

1. In MA, start music on a speaker (for example the Sonos), open its group and add the **LedFx** player. If MA shows *Pairing required*, press Start setup and choose *Connect unpaired* (LedFx has no pairing code).
2. In LedFx, give the device an effect that reacts to sound (for example Energy).
3. Start from a speaker, not from LedFx: if LedFx leads the group, MA locks the group's volume (seen in MA 2.11.2).

Status: deployed 2026-12-27.
