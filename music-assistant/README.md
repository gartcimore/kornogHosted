# Music Assistant

[Music Assistant](https://music-assistant.io) (MA) on Ymir. It plays the music library on drogo to the LAN players (Chromecast, AirPlay, Sonos, DLNA, Home Assistant media players).

**Where it runs:** Ymir (`192.168.0.54`, Synology DSM, Container Manager), deployed by the `ymir_stack` role (`ansible/host_vars/ymir.yml`, tag `ymir`) to `/volume1/docker/music-assistant`.
**Web UI:** `http://192.168.0.54:8095` and `https://music.kornoglab.fr` through Traefik (`rproxy/traefik/dynamic/routes-music.yml`, `lan-vpn`, LAN and VPN only). UniFi local DNS record `music.kornoglab.fr` -> rproxy.

## Design

| Item | Choice |
|---|---|
| Network | `network_mode: host`, so MA sees the players on the LAN (mDNS, SSDP). Ports: `8095` UI, `8097` audio streams |
| Data | `MA_DATA_DIR` = `/volume1/data/containers/volumes/music-assistant` on Ymir (database, settings, cache) |
| Music | drogo `music` share, NFS, read-only, mounted by Docker (named volume `music`) at `/music`. No DSM mount, no password |
| Image | tag + digest, bumped by Renovate |

## drogo NFS export (one-time, drogo DSM)

drogo exports only `video` and `downloads` (to heimdall). For Ymir:

1. drogo DSM > Control Panel > Shared Folder > `music` > Edit > NFS Permissions > Create: server IP `192.168.0.54`, privilege Read only, squash `Map all users to admin` (or no mapping, the files are world-readable), enable asynchronous, allow connections from non-privileged ports. (Control Panel > File Services > NFS must be enabled, NFSv3 is enough.)
2. Check the real path in the share's properties (`/volume1/music` assumed, set `MUSIC_NFS_PATH` in `host_vars/ymir.yml` if different).
3. `ansible-playbook site.yml --tags ymir` (or `docker compose up -d` in the stack directory).

Check: `docker exec music-assistant ls /music`.

## First run

1. Open the UI, create the admin account.
2. Settings > Providers > add **Local Filesystem** (not the SMB one), path `/music`.
3. Home Assistant: Settings > Devices & services > Add > Music Assistant, URL `http://192.168.0.54:8095`.

Status: deployed 2026-12-27. The drogo NFS export exists and the music is mounted read-only at `/music` (234 artist folders). The lights follow it through [LedFx](../ledfx/README.md).
