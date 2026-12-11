#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Wait until a fresh, local Autodesk Licensing Service endpoint answers."""

import ipaddress
import json
import os
from pathlib import Path
import socket
import stat
import sys
import time


def listener(data_path, started_ns):
    try:
        info = data_path.stat()
        if info.st_ctime_ns < started_ns or not stat.S_ISREG(info.st_mode):
            return None
        with data_path.open(encoding="utf-8-sig") as stream:
            address = json.loads(stream.read(4096))["Addr"]
        if not isinstance(address, str):
            return None
        host, port = address.rsplit(":", 1)
        if host.startswith("[") and host.endswith("]"):
            host = host[1:-1]
        ip = ipaddress.ip_address(host)
        if ip.is_loopback and port.isascii() and port.isdecimal() and 1 <= int(port) <= 65535:
            return str(ip), int(port)
    except (OSError, ValueError, TypeError, KeyError):
        pass  # The service may still be creating its endpoint file.
    return None


def services_alive(services):
    for name, pid in services:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            print(f"{name} exited before Inventor launch.", file=sys.stderr)
            return False
    return True


def main(data_path, started_ns, identity_pid, licensing_pid, timeout):
    services = (("Identity Manager", int(identity_pid)), ("Autodesk Licensing Service", int(licensing_pid)))
    deadline = time.monotonic() + int(timeout)
    while services_alive(services):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            # A live service that answers late was fine with the old fixed
            # delay; let the caller warn and continue instead of failing.
            print("Timed out waiting for Autodesk Licensing Service.", file=sys.stderr)
            return 3
        address = listener(Path(data_path), int(started_ns))
        if address:
            try:
                with socket.create_connection(address, timeout=min(remaining, 0.2)):
                    return 0 if services_alive(services) else 1
            except OSError:
                pass
        time.sleep(min(max(deadline - time.monotonic(), 0), 0.1))
    return 1


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
