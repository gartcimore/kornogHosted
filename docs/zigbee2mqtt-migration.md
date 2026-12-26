# Zigbee2MQTT: move from Ymir to the `zigbee` guest

> Guest access: these commands use `gart` with `sudo` (guide section 7i, phase 1 done). On a guest that has no `gart` user yet, use `root@192.168.0.24` and drop the `sudo`.

Zigbee2MQTT (z2m) runs today as a container on Ymir (Synology), behind nginx-proxy (`z2m.kornoglab.fr` -> `192.168.0.54:8099`). It moves to its own LXC guest on orisa: `zigbee`, VMID 124, `192.168.0.24`, behind Traefik on `rproxy`. Background and design: [orisa-proxmox-setup.md](orisa-proxmox-setup.md) section 7h.

Facts used below:

| Item | Value |
|---|---|
| Coordinator | SLZB-MR3, `tcp://192.168.0.10:6638` (network, no USB) |
| MQTT broker | Mosquitto on Home Assistant, `mqtt://192.168.0.30:1883` |
| Frontend | port 8099 (WebSocket) |
| Data on the guest | `/opt/zigbee2mqtt/data` |
| Controller commands | run from `ansible/` on the workstation |

**Every step marked [OWNER] is an action on the lab (ssh, Ansible apply, UniFi, Ymir, Home Assistant) that only the owner runs.** Nothing in this repo has been applied.

**Rule: only one z2m instance may talk to the coordinator at a time.** Two instances fight over the TCP socket and can corrupt the network state. The order below (stop on Ymir, then start on the guest) is not optional.

## 0. Preflight

1. [OWNER] Find the z2m data directory on Ymir (the `Z2M_DATA_DIR` of the running container, `volumes/zigbee2mqtt`). Below it is `<YMIR_Z2M_DIR>`.
2. [OWNER] Back it up before touching anything, with z2m still running is fine for a first copy:
   ```bash
   ssh gart@192.168.0.54 'sudo tar -C <YMIR_Z2M_DIR> -czf /volume1/data/z2m-backup-$(date +%F).tgz .'
   ```
   It must contain `configuration.yaml`, `database.db`, `coordinator_backup.json`, `state.json`. Keep the archive until the Ymir container is retired (step 8). The archive holds the network key: keep it private.
3. [OWNER] Note the Zigbee identity from `configuration.yaml` (section `advanced:`): `network_key`, `pan_id`, `ext_pan_id`, `channel`. If `advanced.network_key` is absent or `GENERATE`, z2m generated one and stored it in `coordinator_backup.json` (and wrote it into `configuration.yaml`); use the value in the file. The key must stay identical, otherwise every device must be re-paired.
4. [OWNER] Note the z2m image version on Ymir (`docker inspect zigbee2mqtt --format '{{.Config.Image}}'` and the version in the frontend, Settings > About). The guest pulls `koenkk/zigbee2mqtt:latest`. If the Ymir version is old, pin it in `zigbee2mqtt/docker-compose.yml` for the move, upgrade later.
5. [OWNER] On Home Assistant, check the Mosquitto add-on: a login for z2m exists (the one already in the Ymir `configuration.yaml`) and Mosquitto listens on the LAN (port 1883). Nothing changes there: same broker, same `base_topic: zigbee2mqtt`, same discovery prefix, so Home Assistant's MQTT integration keeps its devices and entities.
6. [OWNER] Create the secret file once, from the repo root, using the values from step 3 (the plain file is gitignored):
   ```bash
   cp zigbee2mqtt/secret.yaml.sample zigbee2mqtt/secret.yaml   # edit: mqtt_user, mqtt_password, network_key, pan_id, ext_pan_id
   git secret add zigbee2mqtt/secret.yaml && git secret hide
   git add .gitsecret/paths/mapping.cfg zigbee2mqtt/secret.yaml.secret && git commit -m "zigbee2mqtt: encrypted secrets"
   ```
   On a new checkout: `git secret reveal`.

## 1. Create the guest (without starting z2m)

[OWNER] Look first, then apply. `-e compose_stack_autostart=false` installs the files and the unit but does not enable or start z2m:

```bash
cd ansible
ansible-playbook site.yml --limit orisa,zigbee --check --diff -K
ansible-playbook site.yml --limit orisa,zigbee -K -e compose_stack_autostart=false
```

(`--check` cannot show the guest's inner tasks, because the guest does not exist yet. It shows that the guest would be created.) The guest is included in the nightly vzdump (`--all`) from the next night.

Check: `ssh gart@192.168.0.24 'sudo docker --version; sudo ls -l /opt/zigbee2mqtt /opt/zigbee2mqtt/data; systemctl is-enabled zigbee2mqtt'` shows Docker, `docker-compose.yml`, `data/secret.yaml` (mode 600), a base `data/configuration.yaml`, and the unit not enabled.

## 2. Copy the data

[OWNER] Stop z2m on Ymir first so the database is consistent, and keep it stopped from here on:

```bash
ssh gart@192.168.0.54 'cd <YMIR_STACK_DIR> && sudo /usr/local/bin/docker compose stop zigbee2mqtt'
```

Copy the data through the workstation (no direct Ymir-to-guest ssh needed):

```bash
ssh gart@192.168.0.54 'sudo tar -C <YMIR_Z2M_DIR> -cf - .' | ssh gart@192.168.0.24 'sudo tar -C /opt/zigbee2mqtt/data -xpf -'
ssh gart@192.168.0.24 'sudo chmod 600 /opt/zigbee2mqtt/data/configuration.yaml /opt/zigbee2mqtt/data/secret.yaml; sudo ls -l /opt/zigbee2mqtt/data'
```

This overwrites the base `configuration.yaml` with the migrated one, which keeps friendly names, groups and device settings. If the copy also brought an old `secret.yaml`, restore the repo's copy: `ansible-playbook site.yml --limit zigbee --tags stacks -e compose_stack_autostart=false`.

Then edit `/opt/zigbee2mqtt/data/configuration.yaml` on the guest:
- `serial.port: tcp://192.168.0.10:6638`, `serial.adapter: ember` (unchanged if already so).
- `mqtt.server: mqtt://192.168.0.30:1883`, same `base_topic`.
- `frontend.port: 8099`.
- Optional: replace the plain MQTT password and network key with `'!secret mqtt_password'`, `'!secret network_key'` etc., so the file no longer holds secrets. Values in `secret.yaml` must equal the old ones (preflight step 3), otherwise the key changes.
- Check that `advanced.network_key`, `pan_id`, `ext_pan_id`, `channel` are the values noted in the preflight.

## 3. Start on the guest

[OWNER]
```bash
ssh gart@192.168.0.24 'sudo systemctl enable --now zigbee2mqtt; sleep 20; sudo docker logs --tail 50 zigbee2mqtt'
```
To keep it enabled in later Ansible runs, nothing else is needed: a run without `compose_stack_autostart=false` keeps it enabled and restarts it when files changed.

## 4. Verify

[OWNER]
1. Log: "Zigbee2MQTT started", coordinator connected over TCP, MQTT connected, no "re-pair"/"network key changed" or "Failed to start" messages. (If z2m reports it cannot find the network and wants to form a new one, **stop**: `systemctl stop zigbee2mqtt`, recheck the network identity, do not let it run, see rollback.)
2. Frontend: `http://192.168.0.24:8099`. All devices are listed; mains-powered ones show recent "last seen" within minutes.
3. Trigger a device (a switch or a light) from the frontend and physically.
4. Home Assistant: Settings > Devices > MQTT. The same devices and entities, no duplicates, none "unavailable" after a few minutes. Battery devices report on their next wake-up.
5. `ssh root@192.168.0.12 'pct status 124'` and the next night's vzdump contains 124.

## 5. Cutover of the web address

Status 2026-12-26: `z2m.kornoglab.fr` is already served by Traefik (`rproxy/traefik/dynamic/routes-z2m.yml`, LAN only) and the UniFi A record points to `192.168.0.21`, but the route's backend is still Ymir (`http://192.168.0.54:8099`). This was done because the Let's Encrypt certificate served by Ymir's nginx-proxy on `:8553` was not reloaded after renewal and expired. The Home Assistant `dashboard-z2m` iframe uses `https://z2m.kornoglab.fr` (no port). At the cutover only the backend changes:

```bash
# in rproxy/traefik/dynamic/routes-z2m.yml: url: http://192.168.0.54:8099 -> http://192.168.0.24:8099
git commit -m "rproxy: route z2m.kornoglab.fr to the zigbee guest"
cd ansible && ansible-playbook site.yml --limit orisa,rproxy --tags stacks --check --diff -K
ansible-playbook site.yml --limit orisa,rproxy --tags stacks -K
```
Traefik reads the file provider directory live. No DNS change is needed (already `192.168.0.21`). Check `https://z2m.kornoglab.fr` (valid certificate, live log in the frontend works over WebSocket).

## 6. Documentation after the cutover

Already in this branch: guest in `ip-inventory.md`, section 7h, README table. After the cutover, nginx-proxy has no remaining route and is unused (its files are not deleted here). Update the `ip-inventory.md` state of `.24` to "running".

## 7. Retire the Ymir container

[OWNER] Keep the stopped Ymir container and its data for N days (suggest 14). It is the rollback. After N days without problems:
```bash
ssh gart@192.168.0.54 'cd <YMIR_STACK_DIR> && sudo /usr/local/bin/docker compose down'
```
Then archive or delete `<YMIR_Z2M_DIR>` and the `z2m-backup-*.tgz` (they contain the network key). Remove `z2m.conf` from nginx-proxy only if the owner wants to retire nginx-proxy.

## 8. Rollback

Valid until step 7 is done.

1. [OWNER] Stop the guest: `ssh gart@192.168.0.24 'sudo systemctl disable --now zigbee2mqtt'`. Confirm: `docker ps` there is empty.
2. [OWNER] Start the Ymir container: `ssh gart@192.168.0.54 'cd <YMIR_STACK_DIR> && sudo /usr/local/bin/docker compose start zigbee2mqtt'`.
3. [OWNER] Set the backend in `rproxy/traefik/dynamic/routes-z2m.yml` back to `http://192.168.0.54:8099` (`git revert` the cutover commit) and re-run the `rproxy` stacks apply. The UniFi record stays on `192.168.0.21`.
4. Devices paired or renamed while the guest was running exist only on the guest. Copy `database.db` and `configuration.yaml` back first if that matters. If the network was not changed, Ymir's old data is still valid.
5. To remove the guest completely: `pct stop 124 && pct destroy 124` on orisa [OWNER], and remove `zigbee` from `inventory/hosts.yml`.

## Not verified without the lab

- Guest creation, Docker install and the `zigbee2mqtt` unit on the guest (same roles as `rproxy` and `jellyfin`, but not executed).
- That z2m accepts `!secret` for `pan_id`/`ext_pan_id` arrays on the installed z2m version (documented for `secret.yaml`; if not, put those two values in `configuration.yaml` as plain numbers, they are not secret).
- The Ymir paths (`<YMIR_Z2M_DIR>`, `<YMIR_STACK_DIR>`) and the version of the running z2m image.
