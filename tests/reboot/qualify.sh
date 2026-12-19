#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
umask 077
[[ "$(cat /var/lib/cloud/data/instance-id)" == tak-reboot && "$(systemd-detect-virt)" == kvm ]]
state=/root/reboot-check
k() { uds zarf tools kubectl --request-timeout=60s "$@"; }
k -n cloudtak get deployment/cloudtak-tiles statefulset/cloudtak-garage
CLOUDTAK_TILES_FETCH_STRICT=true bash tests/cloudtak-tiles.sh
# Use the locally installed Node runtime. No API token or client key is
# mounted in the disposable desktop namespace.
image="$(k -n cloudtak get deployment cloudtak-tiles -o jsonpath='{.spec.template.spec.containers[?(@.name=="tiles")].image}')"
k create namespace desktop-check
k -n desktop-check run desktop --image="${image}" --image-pull-policy=IfNotPresent \
  --overrides='{"spec":{"automountServiceAccountToken":false,"securityContext":{"runAsNonRoot":true,"runAsUser":101,"seccompProfile":{"type":"RuntimeDefault"}}}}' \
  --restart=Never --command -- node -e 'setTimeout(()=>{},300000)'
k -n desktop-check wait pod/desktop --for=condition=Ready --timeout=120s
k -n desktop-check exec -i desktop -- node -e '
const tls = require("node:tls");
const socket = tls.connect({
  host: "passthrough-ingressgateway.istio-passthrough-gateway.svc",
  port: 8443, servername: "takserver-stream.uds.dev",
  ca: require("node:fs").readFileSync(0)
}, () => {
  console.log("PASS cross-namespace 8443 TLS hostname and chain");
  socket.destroy();
});
socket.setTimeout(15000, () => socket.destroy(new Error("gateway timeout")));
' <"${state}/ca.pem"
k get ns kube-system -o jsonpath='{.metadata.uid}' >"${state}/source-uid"
pod="$(k -n takserver get pods -l app.kubernetes.io/name=postgresql -o jsonpath='{.items[0].metadata.name}')"
k exec -n takserver "${pod}" -c postgresql -- pg_dump -U postgres -w -Fc --no-acl -d cot >"${state}/cot.dump"
