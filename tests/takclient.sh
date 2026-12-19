#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# TakClient end to end (ADR 24, issue #288):
# 1. Apply a TakClient and verify its certificate and data package.
# 2. Connect and check TAK lists its callsign.
# 3. Hold streaming sessions, delete it, and require immediate revoke,
#    rejected reconnect, surviving controls, and unchanged TAK pod identity.
# Before step 1 it checks the ServiceAccounts: only the watcher account can
# read the TAK CA key, and the admission pods' account can read no Secret.
#
# The certificate and key exist only in Secret takclients/<name> and in a
# temporary directory here, which is removed on exit.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
k() { uds zarf tools kubectl "$@"; }
run_id="$(python3 -c 'import uuid; print(uuid.uuid4().hex)')"
name="${TAKCLIENT_NAME:-takclient-test}"
if [[ ${#name} -lt 4 || ! "${name}" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
  echo "TAKCLIENT_NAME must be a valid DNS label of 4 to 63 characters" >&2
  exit 1
fi
created=false
domain="${DOMAIN:-uds.dev}"
work="$(mktemp -d)"
pf=""
cleanup() {
  if [[ -n "${pf}" ]]; then kill "${pf}" 2>/dev/null || true; fi
  if [[ "${created}" == true ]]; then
    k delete takclient -n takclients -l "tak.uds.dev/test-run=${run_id}" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  fi
  rm -rf "${work}"
}
trap cleanup EXIT

gw_port=""
if [[ -f /tmp/tak-gateway-port ]]; then
  gw_port="$(tr -d '[:space:]' < /tmp/tak-gateway-port)"
fi
if [[ -z "${gw_port}" ]]; then
  gw_port=28443
  k -n istio-passthrough-gateway port-forward svc/passthrough-ingressgateway "${gw_port}:443" >/tmp/takclient-pf.log 2>&1 &
  pf=$!
  sleep 3
fi

echo "== create TakClient ${name}"
k get crd takclients.tak.uds.dev -o name

echo "== ServiceAccounts"
uuid="pepr-c72fcf944a4f43bbb386d22371aa640f"
admission_sa="system:serviceaccount:pepr-system:${uuid}"
watcher_sa="system:serviceaccount:pepr-system:${uuid}-watcher"
can() { k auth can-i "$@" 2>/dev/null || true; }
expect() {
  local want="$1" who="$2"; shift 2
  local got
  got="$(can "$@" --as="${who}")"
  if [[ "${got}" != "${want}" ]]; then
    echo "kubectl auth can-i $* --as=${who}: got '${got}', want '${want}'" >&2
    exit 1
  fi
}
expect yes "${watcher_sa}" get secret/takserver-ca-key -n takserver
expect yes "${watcher_sa}" get secret/takclient-enrollment -n takserver
expect no "${admission_sa}" get secret/takclient-enrollment -n takserver
expect no "system:serviceaccount:takclients:default" get secret/takclient-enrollment -n takserver
expect yes "${watcher_sa}" create secrets -n takclients
expect no "${admission_sa}" get secret/takserver-ca-key -n takserver
expect no "${admission_sa}" list secrets --all-namespaces
expect no "${admission_sa}" get secrets -n takclients
expect no "${admission_sa}" patch takclients.tak.uds.dev -n takclients
expect yes "${admission_sa}" get configmap/core-config -n takserver
expect no "${watcher_sa}" get secret/takserver-db -n takserver
for app in "${uuid}:${uuid}" "${uuid}-watcher:${uuid}-watcher"; do
  account="$(k get deploy "${app%%:*}" -n pepr-system -o jsonpath='{.spec.template.spec.serviceAccountName}')"
  [[ "${account}" = "${app##*:}" ]] || { echo "deploy ${app%%:*} runs as '${account}', want '${app##*:}'" >&2; exit 1; }
done
k create -f - <<YAML
apiVersion: tak.uds.dev/v1alpha1
kind: TakClient
metadata:
  name: ${name}
  namespace: takclients
  labels:
    tak.uds.dev/test-run: "${run_id}"
spec:
  callsign: ${name}
  groups:
    - Operators
YAML
created=true
if ! k wait takclient "${name}" -n takclients --for=condition=Ready --timeout=300s; then
  filter="${script_dir}/../.github/scripts/redact-then-filter.sh"
  k get takclient "${name}" -n takclients -o yaml 2>/dev/null | "${filter}" >&2 || echo "omitted unsanitizable takclient" >&2
  k logs -n pepr-system -l pepr.dev/controller=watcher 2>/dev/null | "${filter}" --tail 100 >&2 || echo "omitted unsanitizable watcher log" >&2
  exit 1
fi
k get takclient "${name}" -n takclients -o jsonpath='{.status.conditions[0].message}{"\n"}'
finalizers="$(k get takclient "${name}" -n takclients -o jsonpath='{.metadata.finalizers}')"
grep -q 'pepr.dev/finalizer' <<< "${finalizers}" || { echo "TakClient has no Pepr finalizer: ${finalizers}" >&2; exit 1; }

secret() { k get secret "${name}" -n takclients -o "jsonpath={.data.$1}" | base64 -d; }
secret client\\.pem > "${work}/client.pem"
secret client\\.key > "${work}/client.key"
secret ca\\.pem > "${work}/ca.pem"
secret package\\.zip > "${work}/package.zip"
k get secret "${name}" -n takclients -o json | python3 -c '
import json, sys
assert "user-password" not in json.load(sys.stdin)["data"], "device Secret exposes enrollment capability"
'

serial="$(k get takclient "${name}" -n takclients -o jsonpath='{.metadata.annotations.tak\.uds\.dev/serial}')"
openssl verify -CAfile "${work}/ca.pem" "${work}/client.pem"
actual_serial="$(openssl x509 -in "${work}/client.pem" -noout -serial | cut -d= -f2)"
python3 - "${actual_serial}" "${serial}" <<'PY_SERIAL'
import sys
assert int(sys.argv[1], 16) == int(sys.argv[2], 16), "certificate serial differs from resource"
PY_SERIAL
python3 - "${work}/package.zip" "${name}" "takserver-stream.${domain}" <<'PY'
import sys, zipfile
path, name, host = sys.argv[1:]
names = zipfile.ZipFile(path).namelist()
want = ["MANIFEST/manifest.xml", "certs/server.pref", "certs/truststore.p12", f"certs/{name}.p12"]
assert names == want, names
pref = zipfile.ZipFile(path).read("certs/server.pref").decode()
assert f"{host}:8089:ssl" in pref, pref
print("data package:", ", ".join(names))
PY

# Always reuse the original export, including after each restart. Historical
# endpoints can outlive a connection. Send a fresh CoT UID on every check
# so a pre-restart record cannot satisfy the next lookup.
check_stream() {
  echo "== verify the published streaming name and original device identity"
  python3 - "${work}" "${gw_port}" "${name}" "${domain}" <<'PY'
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
PY

}
check_stream

echo "== a restart of TAK messaging and of the operator does not reissue the certificate (issue #939)"
# The operator registers every client again when messaging becomes Available,
# and reconciles on its own start. Neither may issue a new certificate while the
# Secret, the private enrollment state and the serial are all still there.
secret_uid="$(k get secret "${name}" -n takclients -o jsonpath='{.metadata.uid}')"
restart_and_check() {
  local what="$1" deploy="$2" namespace="$3" now_serial now_uid
  k rollout restart "deployment/${deploy}" -n "${namespace}"
  k rollout status "deployment/${deploy}" -n "${namespace}" --timeout=300s
  # Give the operator time to act on the restart before looking.
  sleep 45
  k wait takclient "${name}" -n takclients --for=condition=Ready --timeout=300s
  now_serial="$(k get takclient "${name}" -n takclients -o jsonpath='{.metadata.annotations.tak\.uds\.dev/serial}')"
  now_uid="$(k get secret "${name}" -n takclients -o jsonpath='{.metadata.uid}')"
  if ! secret 'client\.pem' | cmp -s "${work}/client.pem" -; then
    echo "After restarting ${what}, the device certificate changed or could not be read (#939)" >&2
    exit 1
  fi
  if [[ "${now_serial}" != "${serial}" || "${now_uid}" != "${secret_uid}" ]]; then
    echo "A restart of ${what} reissued the certificate of ${name}: serial ${serial} -> ${now_serial}, Secret uid changed: $([[ "${now_uid}" != "${secret_uid}" ]] && echo yes || echo no)" >&2
    local filter="${script_dir}/../.github/scripts/redact-then-filter.sh"
    # The operator logs the condition that forced the issue (never a value).
    k logs -n pepr-system -l pepr.dev/controller=watcher --all-containers --tail=-1 2>/dev/null \
      | "${filter}" --grep "TakClient ${name}" --tail 40 >&2 || echo "omitted unsanitizable watcher log" >&2
    exit 1
  fi
  check_stream
  echo "PASS: a restart of ${what} left the certificate of ${name} as it was (serial ${now_serial})"
}
restart_and_check "TAK messaging" takserver-messaging takserver
restart_and_check "the operator" "${uuid}-watcher" pepr-system

echo "== delete revokes access without a TAK restart"
cert_dir="$("${script_dir}/extract-certs.sh")"
key_pass="$("${script_dir}/keystore-pass.sh")"
TAKCLIENT_TEST_RUN="${run_id}" TAKCLIENT_KEY_PASS="${key_pass}" python3 "${script_dir}/takclient-revocation.py" \
  "${work}" "${gw_port}" "${name}" "${domain}" "${cert_dir}"
if k get secret "${name}" -n takclients >/dev/null 2>&1; then
  echo "Secret takclients/${name} is still there after delete" >&2
  exit 1
fi
k get secret takclient-enrollment -n takserver -o json | python3 -c '
import json, sys
assert sys.argv[1] not in json.load(sys.stdin).get("data", {}), "private credential was not cleaned up"
' "${name}"
