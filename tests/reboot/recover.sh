#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
# Runs on the disposable runner only after the source VM powers off.
set -euo pipefail
umask 077
[[ "${GITHUB_ACTIONS:-}" == true && -s cot.dump && -s source-uid && -s marker ]]
name="restore-${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"
export KUBECONFIG="${PWD}/restore.config"
./k3d cluster create "${name}" --agents 2 --wait --timeout 5m --kubeconfig-update-default=false --kubeconfig-switch-context=false
trap './k3d cluster delete "${name}"' EXIT
./k3d kubeconfig get "${name}" >"${KUBECONFIG}"
k() { ./uds zarf tools kubectl --context "k3d-${name}" --request-timeout=120s "$@"; }
target="$(k get ns kube-system -o jsonpath='{.metadata.uid}')"
[[ -n "${target}" && "${target}" != "$(cat source-uid)" ]]
k wait nodes --all --for=condition=Ready --timeout=120s
openssl rand -hex 32 | tr -d '\n' >password
k create secret generic database --from-file=password
for index in 0 1; do
  node="k3d-${name}-agent-${index}"
  pod="restore-${index}"
  k create -f - <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: ${pod}
spec:
  nodeName: ${node}
  automountServiceAccountToken: false
  containers:
    - name: postgres
      image: ghcr.io/jonathanagustin/uds-takserver/postgis:18-3.6@sha256:cf3ad95f478365dbfd2c0fc6d0264853b5ae0812dce3a44f4c56f5f87bcc596a
      env:
        - name: POSTGRES_PASSWORD
          valueFrom:
            secretKeyRef: {name: database, key: password}
      readinessProbe:
        exec:
          command: [pg_isready, -h, 127.0.0.1, -U, postgres]
        periodSeconds: 3
YAML
  k wait "pod/${pod}" --for=condition=Ready --timeout=240s
  k exec "${pod}" -- createdb -U postgres cot
  k exec -i "${pod}" -- pg_restore -U postgres --exit-on-error --no-owner --no-acl -d cot <cot.dump
  result="$(k exec "${pod}" -- psql -X -U postgres -d cot -Atc 'SELECT marker FROM reboot_probe')"
  [[ "${result}" == "$(cat marker)" ]]
  echo "PASS restored cot on ${node} with original marker"
  if [[ "${index}" == 0 ]]; then
    docker kill "${node}"
    for _ in {1..36}; do
      readiness="$(k get node "${node}" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
      if [[ "${readiness}" == False || "${readiness}" == Unknown ]]; then break; fi
      sleep 5
    done
    [[ "${readiness}" == False || "${readiness}" == Unknown ]]
  fi
done
