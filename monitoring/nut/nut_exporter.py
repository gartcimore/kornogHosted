#!/usr/bin/env python3
"""Minimal NUT to Prometheus exporter (standard library only).

Why it exists: druggeri/nut_exporter 3.3.0 and hon95/prometheus-nut-exporter 1.2.1 both
fail against the UniFi UPS 2U's upsd (checked 2026-12-18). The first sends `LIST CLIENT
ups`, which that server rejects (ERR INVALID-ARGUMENT) and then waits until timeout. The
second expects a `VER` reply without the `OK ` prefix. This script only uses `LIST VAR`.
Metric names follow druggeri's: network_ups_tools_<variable with dots as underscores>.
Read only, no login. Environment: NUT_SERVER, NUT_PORT, NUT_UPS, LISTEN_PORT.
"""
import os
import re
import socket
from http.server import BaseHTTPRequestHandler, HTTPServer

SERVER = os.environ.get("NUT_SERVER", "192.168.0.138")
PORT = int(os.environ.get("NUT_PORT", "3493"))
UPS = os.environ.get("NUT_UPS", "ups")
LISTEN = int(os.environ.get("LISTEN_PORT", "9199"))
VAR = re.compile(r'^VAR \S+ (\S+) "(.*)"$')


def read_vars():
    with socket.create_connection((SERVER, PORT), timeout=5) as s:
        s.settimeout(5)
        s.sendall(f"LIST VAR {UPS}\n".encode())
        buf = b""
        while not buf.endswith((f"END LIST VAR {UPS}\n").encode()):
            chunk = s.recv(4096)
            if not chunk or buf.startswith(b"ERR"):
                raise OSError("unexpected reply: " + buf[:60].decode(errors="replace"))
            buf += chunk
        s.sendall(b"LOGOUT\n")
    return dict(m.groups() for m in map(VAR.match, buf.decode().splitlines()) if m)


def render():
    try:
        values = read_vars()
    except OSError:
        return "# TYPE network_ups_tools_up gauge\nnetwork_ups_tools_up 0\n"
    out = ["# TYPE network_ups_tools_up gauge", "network_ups_tools_up 1"]
    for key, val in sorted(values.items()):
        name = "network_ups_tools_" + re.sub(r"[^a-z0-9]", "_", key.lower())
        if key == "ups.status":
            out.append(f"# TYPE {name} gauge")
            out += [f'{name}{{flag="{f}"}} 1' for f in val.split()]
            continue
        try:
            out.append(f"{name} {float(val)}")
        except ValueError:
            pass  # text variable (model, serial, ...): not a metric
    return "\n".join(out) + "\n"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.split("?")[0] not in ("/ups_metrics", "/metrics"):
            self.send_error(404)
            return
        body = render().encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    HTTPServer(("", LISTEN), Handler).serve_forever()
