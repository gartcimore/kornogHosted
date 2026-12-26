# Zigbee2MQTT

Zigbee2MQTT bridge as a standalone container. It connects to the SLZB-MR3 coordinator over TCP (`tcp://192.168.0.10:6638`, no USB passthrough) and publishes to the Mosquitto broker on Home Assistant (`192.168.0.30:1883`).

**Where it runs:** the LXC guest `zigbee` on orisa (`192.168.0.24`, VMID 124), deployed by Ansible (`ansible/host_vars/zigbee.yml`, role `compose_stack`) to `/opt/zigbee2mqtt`. It used to run on Ymir. Migration steps and rollback: [`docs/zigbee2mqtt-migration.md`](../docs/zigbee2mqtt-migration.md). Only one instance may talk to the coordinator at a time.

## Files

| File | Purpose |
|---|---|
| `docker-compose.yml` | The service. Data in `${Z2M_DATA_DIR:-./data}`, frontend on port 8099 |
| `.env.sample` | Optional `TZ` and `Z2M_DATA_DIR` (defaults are in the compose file) |
| `secret.yaml.sample` | Template of `secret.yaml`: MQTT login and Zigbee network identity. The plain file is gitignored; only `secret.yaml.secret` (git-secret) is committed |
| `configuration.base.yaml` | Base configuration for a NEW install, copied to `data/configuration.yaml` only when none exists |

`configuration.yaml` in the data directory is not managed after the first install: Zigbee2MQTT rewrites it (friendly names, groups). It is backed up with the guest (vzdump). It reads the secrets with `'!secret <name>'` from `secret.yaml` in the same directory.

## Fresh install (no existing network)

1. `cp secret.yaml.sample secret.yaml`, set the MQTT login, and a new network key (16 numbers 0-255) and ids; `git secret add secret.yaml && git secret hide`.
2. `cd ansible && ansible-playbook site.yml --limit orisa,zigbee -K`.

## Migration from Ymir or the Home Assistant add-on

Use [`docs/zigbee2mqtt-migration.md`](../docs/zigbee2mqtt-migration.md). Keep the network key, `pan_id`, `ext_pan_id` and `channel` of the old install, or all devices must be re-paired.

## MQTT broker (Home Assistant)

- A Mosquitto login for Zigbee2MQTT (read/write on `zigbee2mqtt/#` and `homeassistant/#`), listening on the LAN, port 1883.
- Home Assistant's MQTT integration needs no change while the broker, `base_topic` (`zigbee2mqtt`) and discovery prefix (`homeassistant`) stay the same.

## Notes

- Frontend: `http://192.168.0.24:8099`, and `https://z2m.kornoglab.fr` through Traefik (`rproxy/traefik/dynamic/routes-z2m.yml`, backend still on Ymir until the cutover).
- After editing `secret.yaml` or the compose file, rerun the Ansible command; the unit restarts the stack when a file changed.
