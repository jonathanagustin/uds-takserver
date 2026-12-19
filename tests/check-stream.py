# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
import json, os, socket, ssl, subprocess, sys, time, uuid
work, port, callsign, domain = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
uid = "takclient-" + uuid.uuid4().hex
cert, key = os.path.join(work, "client.pem"), os.path.join(work, "client.key")
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
ctx.load_verify_locations(cafile=os.path.join(work, "ca.pem"))
ctx.load_cert_chain(cert, key)
now = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())
stale = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() + 300))
event = (f'<?xml version="1.0" encoding="UTF-8"?><event version="2.0" uid="{uid}" type="a-f-G-U-C" '
         f'how="m-g" time="{now}" start="{now}" stale="{stale}"><point lat="0" lon="0" hae="0" ce="9999999" le="9999999"/>'
         f'<detail><contact callsign="{callsign}" endpoint="*:-1:stcp"/><takv platform="uds-takclient" version="1"/></detail></event>')
api = f"https://takserver-api.{domain}:{port}/Marti/api/clientEndPoints"
found = False
# A first connection can create the user's groups, and TAK 5.7 then hides
# that subscription (see tests/api-smoke.sh). Reconnect once.
for attempt in range(3):
    with socket.create_connection(("127.0.0.1", port), timeout=20) as raw:
        with ctx.wrap_socket(raw, server_hostname=f"takserver-stream.{domain}") as tls:
            tls.sendall(event.encode())
            for _ in range(10):
                time.sleep(2)
                out = subprocess.run(["curl", "-k", "-fsS", "--max-time", "20", "--cert", cert, "--key", key,
                                      "--resolve", f"takserver-api.{domain}:{port}:127.0.0.1", api],
                                     capture_output=True, text=True).stdout
                if out and any(row.get("uid") == uid for row in json.loads(out)["data"]):
                    found = True
                    break
    if found:
        break
    print(f"attempt {attempt + 1}: {uid} not in the endpoint list yet", file=sys.stderr)
if not found:
    sys.exit(1)
print(f"PASS {uid} connected with verified streaming hostname and published a fresh CoT UID")
