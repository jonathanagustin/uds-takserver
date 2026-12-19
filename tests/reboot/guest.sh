#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
umask 077
[[ "$(cat /var/lib/cloud/data/instance-id)" == tak-reboot && "$(systemd-detect-virt)" == kvm ]]
export CI=true
state=/root/reboot-check
k() { uds zarf tools kubectl --request-timeout=20s "$@"; }
sql() {
  local pod
  pod="$(k -n takserver get pods -l app.kubernetes.io/name=postgresql -o jsonpath='{.items[0].metadata.name}')"
  k exec -n takserver "${pod}" -c postgresql -- psql -X -w -U postgres -d cot -v ON_ERROR_STOP=1 -Atc "$1"
}
ready() {
  k get --raw /readyz >/dev/null &&
    k -n takserver wait --for=condition=Available deployment/takserver-messaging deployment/takserver-api --timeout=15s &&
    k -n pepr-system wait --for=condition=Available deployment/pepr-c72fcf944a4f43bbb386d22371aa640f-watcher --timeout=15s &&
    [[ "$(sql 'SELECT 1')" == 1 ]]
}
case "$1" in
  before)
    mkdir "${state}"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq docker.io docker-compose-v2 jq zstd make rsync python3-yaml curl git openssl >/dev/null
    systemctl enable --now docker
    fallocate -l 8G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
    echo '127.0.0.1 sso.uds.dev takserver-stream.uds.dev takserver-api.uds.dev' >> /etc/hosts
    echo 'fs.inotify.max_user_instances=8192' > /etc/sysctl.d/90-tak.conf
    sysctl -p /etc/sysctl.d/90-tak.conf
    # Keep deployment logs and credentials inside the ephemeral disk.
    report() {
      echo "Guest setup failed on line $1" >&2
      df -h /
      docker ps -a --format '{{.Names}} {{.Status}}'
      k -n takserver get events --sort-by=.lastTimestamp 2>/dev/null | .github/scripts/redact-then-filter.sh --tail 12 || true
      for log in "${state}"/*.log; do
        echo "== ${log##*/}"
        .github/scripts/redact-then-filter.sh --tail 18 < "${log}" || true
      done
    }
    trap 'report "${LINENO}"' ERR
    echo 'Pulling the immutable amd64 TAK dev package'
    uds zarf package pull oci://ghcr.io/jonathanagustin/uds-takserver/ci-packages/takserver@sha256:4c73f278710baaea5ff9dc5ce3a7a1d5a2c3e411451e0b14568da41270ce97cd --output-directory . >"${state}/pull.log" 2>&1
    echo 'Deploying the slim Core checkpoint'
    .github/scripts/deploy-slim-core.sh >"${state}/core.log" 2>&1
    .github/scripts/fit-runner.sh >"${state}/fit.log" 2>&1
    # The pinned OCI package supplies the keyed tag of the images it carries.
    # A plain release tag overrides that default and stalls cert-init.
    sed -i "/^    TAK_IMAGE_TAG:/d" bundle/uds-config.yaml
    echo 'Creating and deploying the TAK bundle'
    uds run create:test-bundle --set FLAVOR=upstream --no-progress >"${state}/create.log" 2>&1
    uds run deploy:test-bundle --with config=bundle/uds-config.yaml --with options=--force-conflicts --no-progress >"${state}/deploy.log" 2>&1
    ;;
  after)
    systemctl is-active docker
    if ! k get --raw /readyz >/dev/null 2>&1; then
      k3d cluster start uds --wait
    fi
    ;;
  *) exit 2 ;;
esac
wait_for_cluster() {
  for attempt in {1..100}; do
    if ready; then return 0; fi
    if (( attempt % 10 == 0 )); then
      df -h /
      free -m
      docker ps -a --format '{{.Names}} {{.Status}}'
      docker exec k3d-uds-server-0 kubectl --request-timeout=5s get --raw /readyz || true
    fi
    sleep 8
  done
  docker logs --tail 60 k3d-uds-server-0 2>&1 | .github/scripts/redact-then-filter.sh --tail 20 || true
  return 1
}
wait_for_cluster
device=reboot-device
secret() { k -n takclients get secret "${device}" -o "jsonpath={.data.$1}" | base64 -d; }
identity() {
  k get ns kube-system -o jsonpath='{.metadata.uid}'
  k -n takclients get secret "${device}" -o jsonpath='{.metadata.uid}'
  k -n takclients get takclient "${device}" -o json | python3 -c '
import json, sys
serial = json.load(sys.stdin)["metadata"]["annotations"]["tak.uds.dev/serial"]
assert serial
print(serial)'
  k -n takserver get secret takclient-enrollment -o jsonpath='{.metadata.uid}'
}
if [[ "$1" == before ]]; then
  cat /proc/sys/kernel/random/uuid > "${state}/marker"
  sql "CREATE TABLE reboot_probe (marker uuid PRIMARY KEY); INSERT INTO reboot_probe VALUES ('$(cat "${state}/marker")')"
  k create -f - <<YAML
apiVersion: tak.uds.dev/v1alpha1
kind: TakClient
metadata:
  name: ${device}
  namespace: takclients
spec:
  callsign: ${device}
  groups: [Operators]
YAML
  k -n takclients wait "takclient/${device}" --for=condition=Ready --timeout=300s
  identity > "${state}/identity"
  for f in client.pem client.key ca.pem; do secret "${f/./\\.}" > "${state}/${f}"; done
else
  sleep 60
  k -n takclients wait "takclient/${device}" --for=condition=Ready --timeout=300s
fi
[[ "$(sql 'SELECT marker FROM reboot_probe')" == "$(cat "${state}/marker")" ]]
identity > "${state}/observed"
if ! cmp "${state}/observed" "${state}/identity" || ! secret 'client\.pem' | cmp - "${state}/client.pem"; then
  echo 'Device state changed. Comparing object identities and serial.'
  diff -u "${state}/identity" "${state}/observed" || true
  k logs -n pepr-system -l pepr.dev/controller=watcher --all-containers --tail=-1 |
    .github/scripts/redact-then-filter.sh --grep 'TakClient reboot-device: issuing a certificate because' --tail 20 || true
  exit 1
fi
uds zarf tools kubectl -n istio-passthrough-gateway port-forward svc/passthrough-ingressgateway 28443:443 8443:8443 8089:8089 >"${state}/forward.log" 2>&1 &
pf=$!
trap 'kill "${pf}" 2>/dev/null || true' EXIT
sleep 5
python3 tests/check-stream.py "${state}" 28443 "${device}" uds.dev
# Verify the desktop ports separately from the shared 443 SNI listener.
host=takserver-stream.uds.dev
openssl s_client -connect 127.0.0.1:8089 -servername "${host}" -verify_hostname "${host}" \
  -verify_return_error -CAfile "${state}/ca.pem" -cert "${state}/client.pem" -key "${state}/client.key" \
  </dev/null >/dev/null
status="$(curl --silent --show-error --noproxy '*' --max-time 30 --resolve "${host}:8443:127.0.0.1" \
  --cacert "${state}/ca.pem" --cert "${state}/client.pem" --key "${state}/client.key" \
  --output "${state}/version" --write-out '%{http_code}' "https://${host}:8443/Marti/api/version")"
[[ "${status}" == 200 && -s "${state}/version" ]]
echo "PASS $1 reboot: verified desktop hostname on 8089 and authenticated HTTPS on 8443"
echo "PASS $1 reboot: PostgreSQL marker, cluster, Secret, certificate and live client"
