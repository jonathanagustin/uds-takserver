#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
umask 077
[[ "$(cat /var/lib/cloud/data/instance-id)" == tak-reboot && "$(systemd-detect-virt)" == kvm ]]
state=/root/reboot-check
k() { uds zarf tools kubectl --request-timeout=60s "$@"; }
k get ns kube-system -o jsonpath='{.metadata.uid}' >"${state}/source-uid"
pod="$(k -n takserver get pods -l app.kubernetes.io/name=postgresql -o jsonpath='{.items[0].metadata.name}')"
k exec -n takserver "${pod}" -c postgresql -- pg_dump -U postgres -w -Fc --no-acl -d cot >"${state}/cot.dump"

k -n cloudtak get deployment/cloudtak-tiles statefulset/cloudtak-garage
CLOUDTAK_TILES_FETCH_STRICT=true bash tests/cloudtak-tiles.sh
# Use the locally installed Node runtime. No API token or client key is
# mounted in the disposable desktop namespace.
image="$(k -n cloudtak get deployment cloudtak-tiles -o jsonpath='{.spec.template.spec.containers[?(@.name=="tiles")].image}')"
[[ -n "${image}" ]]
k create namespace desktop-check
# A fresh namespace lacks the Zarf registry pull secret. Pass only that
# credential to the kubelet, without printing or mounting it in the pod.
k -n cloudtak get secret private-registry -o json |
  jq -e 'select(.type == "kubernetes.io/dockerconfigjson") |
    {apiVersion, kind, type, data, metadata: {name: "private-registry", namespace: "desktop-check"}}' |
  k create -f - >/dev/null
k create -f - <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: desktop
  namespace: desktop-check
spec:
  imagePullSecrets: [{name: private-registry}]
  automountServiceAccountToken: false
  restartPolicy: Never
  securityContext:
    runAsNonRoot: true
    runAsUser: 101
    runAsGroup: 101
    seccompProfile: {type: RuntimeDefault}
  containers:
    - name: desktop
      image: "${image}"
      imagePullPolicy: IfNotPresent
      command: ["node", "-e", "setTimeout(()=>{},300000)"]
      securityContext:
        allowPrivilegeEscalation: false
        capabilities: {drop: ["ALL"]}
      resources:
        requests: {cpu: 5m, memory: 32Mi}
        limits: {memory: 128Mi}
YAML
if ! k -n desktop-check wait pod/desktop --for=condition=Ready --timeout=120s; then
  k -n desktop-check get pod desktop -o wide
  k -n desktop-check get events | .github/scripts/redact-then-filter.sh --tail 12
  exit 1
fi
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
