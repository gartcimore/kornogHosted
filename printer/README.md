# Printer: HP DeskJet 3520

| | |
|---|---|
| Model | HP DeskJet 3520 e-All-in-One (USB id `03f0:b011`), 2.4 GHz Wi-Fi only, WPA2-PSK |
| Address | `192.168.0.35`, UniFi fixed-IP reservation (see [ip-inventory](../docs/ip-inventory.md)) |
| Wi-Fi | SSID `plop` (main LAN, "wu tang lan"), so every PC can reach it |
| Name | `HPC8CBB8528282.local` (mDNS), web page at `http://192.168.0.35/` |
| CUPS queue on pachimari | `Deskjet_3520_series`, URI `ipp://HPC8CBB8528282.local:631/ipp/print` |

## Change its Wi-Fi (no WPS needed)

The front panel wizard works but is slow to type on, and the UniFi APs have no WPS button.
[`join_wifi.py`](join_wifi.py) does it over USB from any Linux PC with HPLIP installed
(pachimari has it), as a normal user, no root:

1. Plug the printer into the PC by USB and check the link holds:
   `lsusb | grep 03f0` must show `Deskjet 3520 series`. If `journalctl -k` shows
   `Cannot enable. Maybe the USB cable is bad?` / `error -71`, unplug, power-cycle the
   printer, replug (use a rear port, no hub). That happened on 2026-12-27 after a boot.
2. See what the printer sees (changes nothing):
   ```bash
   cd /usr/share/hplip && /usr/bin/python3 ~/depots/kornogHosted/printer/join_wifi.py --scan
   ```
3. Join a network. The password prompt does not echo, and the password only goes to the printer:
   ```bash
   cd /usr/share/hplip && /usr/bin/python3 ~/depots/kornogHosted/printer/join_wifi.py plop
   ```
   It ends with `Joined plop, IP address: 192.168.0.35`.
4. Unplug USB. Check `ping 192.168.0.35` and `lpstat -p Deskjet_3520_series`.

Ignore the `SyntaxWarning`, `hp-systray` and `dbus` messages HPLIP prints. The script must run
from `/usr/share/hplip` with the system `/usr/bin/python3` (HPLIP's modules live there).

### How it works

The 3520 speaks LEDM: small HTTP/XML requests tunnelled over USB by HPLIP's `hpmud` layer.
The script makes the same calls as HPLIP's own wifi setup (`/usr/share/hplip/base/LedmWifi.py`):

| Step | LEDM request |
|---|---|
| list adaptors | `GET /IoMgmt/Adapters` (Wifi0 is the radio) |
| power the radio on | `PUT /IoMgmt/Adapters/Wifi0` |
| find the network | `GET /IoMgmt/Adapters/Wifi0/WifiNetworks/SSID=<ssid>` (mode + encryption) |
| send SSID + passphrase | `PUT /IoMgmt/Adapters/Wifi0/Profiles/Active` (both hex-encoded in the XML) |
| read the address | `GET /IoMgmt/Adapters/Wifi0/Protocols` |

## Other ways

- Front panel: Wireless, Wireless Setup Wizard, pick the SSID, type the password.
- If it already has an IP: its web page, Network, Wireless.
- Not on `plopIoT`: that VLAN (`192.168.6.0/24`) would separate it from the PCs.

## Clean-up

An old CUPS queue `Deskjet_3520_usb` (URI `///dev/null`) is left on pachimari:
`lpadmin -x Deskjet_3520_usb`.
