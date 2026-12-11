# SPDX-License-Identifier: MIT
import json
import os
from pathlib import Path
import socket

with socket.socket() as server:
    server.bind(("127.0.0.1", 0))
    server.listen()
    data = Path(os.environ["WINEPREFIX"]) / "drive_c/ProgramData/Autodesk/AdskLicensingService/AdskLicensingService.data"
    data.parent.mkdir(parents=True, exist_ok=True)
    pending = data.with_suffix(".pending")
    pending.write_text(json.dumps({"Addr": f"127.0.0.1:{server.getsockname()[1]}"}), encoding="utf-8-sig")
    pending.replace(data)
    while True:
        client, _ = server.accept()
        client.close()
