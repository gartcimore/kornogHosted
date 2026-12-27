#!/usr/bin/python3
"""Join an HP printer on USB to a Wi-Fi network, using HPLIP's LEDM wifi module.

Written for the HP DeskJet 3520 (LEDM firmware). It makes the same calls as HPLIP's
own wifi setup for LEDM printers:
  getWifiAdaptorID -> setAdaptorPower -> performScan(ssid) -> associate -> getIPConfiguration

The passphrase is read with getpass, sent only to the printer over USB, and never
printed or saved.

Usage (as a normal user, from HPLIP's directory so its imports resolve):
  cd /usr/share/hplip && /usr/bin/python3 /path/to/join_wifi.py SSID
  cd /usr/share/hplip && /usr/bin/python3 /path/to/join_wifi.py --scan
Options:
  --scan       list the networks the printer sees, change nothing
  --uri URI    use this HPLIP device URI instead of the first HP printer found on USB
"""
import argparse
import getpass
import sys
import time

sys.path.insert(0, '/usr/share/hplip')

from base import device  # noqa: E402
from base import LedmWifi as W  # noqa: E402


def find_usb_printer():
    found = device.probeDevices(bus=['usb'])
    uris = sorted(found)
    if not uris:
        sys.exit('No HP printer found on USB (check `lsusb | grep 03f0`).')
    if len(uris) > 1:
        print('Several HP devices on USB, using the first:', *uris, sep='\n  ')
    return uris[0]


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('ssid', nargs='?', help='Wi-Fi network to join')
    ap.add_argument('--scan', action='store_true', help='only list visible networks')
    ap.add_argument('--uri', help='HPLIP device URI (default: first HP printer on USB)')
    args = ap.parse_args()
    if not args.scan and not args.ssid:
        ap.error('give an SSID, or --scan')

    uri = args.uri or find_usb_printer()
    print('Printer:', uri)
    d = device.Device(uri)
    d.open()
    try:
        adaptors = W.getWifiAdaptorID(d)
        _, name, _, _ = W.setAdaptorPower(d, adaptors)
        if not name:
            sys.exit('Could not power on the wifi adaptor (is this an LEDM printer?).')

        if args.scan:
            scan = W.performScan(d, name)
            for i in range(scan.get('numberofscanentries', 0)):
                print('  %-24s ch %-3s %-10s signal %s' % (
                    scan.get('ssid-%d' % i), scan.get('channel-%d' % i),
                    scan.get('encryptiontype-%d' % i), scan.get('signalstrength-%d' % i)))
            print('Current IP:', W.getIPConfiguration(d, name)[0])
            return

        scan = W.performScan(d, name, args.ssid)
        if not scan.get('numberofscanentries'):
            sys.exit('The printer does not see SSID %r (2.4 GHz only).' % args.ssid)
        mode = scan.get('communicationmode-0', 'infrastructure')
        enc = scan.get('encryptiontype-0', 'WPA_PSK')
        print('Found %r (%s, %s).' % (args.ssid, mode, enc))

        key = getpass.getpass('Wi-Fi password for %s (not shown): ' % args.ssid)
        if not key:
            sys.exit('No password entered, nothing sent.')
        ret = W.associate(d, name, args.ssid, mode, enc, key)
        del key
        print('Sent to the printer (HTTP code %s). Waiting for an IP address...' % ret.get('errorreturn'))

        for _ in range(18):
            time.sleep(5)
            ip = W.getIPConfiguration(d, name)[0]
            if ip and ip != '0.0.0.0':
                print('Joined %s, IP address: %s' % (args.ssid, ip))
                break
        else:
            print('No IP address after 90 s: check the password, then rerun.')
    finally:
        d.close()


if __name__ == '__main__':
    main()
