#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "${0}")"
tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT
cp Dockerfile Probe.java ../../charts/takserver/files/health/Health.java "${tmp}/"
key=$(cd "${tmp}"; sha256sum Dockerfile Probe.java Health.java | sha256sum | cut -d' ' -f1)
tag=uds-lab-health:${key}
label=org.uds-takserver.health.inputs
check() (
  [[ $(docker image inspect --format "{{ index .Config.Labels \"${label}\" }}" "${1}") == "${key}" ]] ||
    { echo "Health inputs changed. Rebuild the fixture." >&2; exit 1; }
  cid=$(docker run --network none -d "${1}")
  trap 'docker rm -f "${cid}" >/dev/null' EXIT
  for _ in {1..30}; do
    if docker logs "${cid}" 2>&1 | grep -Fx UDS_HEALTH_PASS >&2; then return 0; fi
    sleep 1
  done
  docker logs "${cid}" >&2
  exit 1
)
case ${1:-} in
  build|publish)
    docker build --network none --platform linux/amd64 --label "${label}=${key}" -t "${tag}" "${tmp}" >&2
    id=$(docker image inspect --format '{{.Id}}' "${tag}")
    check "${id}"
    if [[ ${1} == publish ]]; then
      repo=${2:?Provide the destination registry/repository}
      [[ ${repo} == */* && ${repo} != *@* && ${repo##*/} != *:* ]] || exit 2
      docker tag "${id}" "${repo}:${key}"
      docker push "${repo}:${key}" | tee "${tmp}/push.log" >&2
      digest=$(awk '/digest: sha256:/{print $3}' "${tmp}/push.log")
      [[ ${digest} =~ ^sha256:[a-f0-9]{64}$ ]] || exit 1
      echo "${repo}@${digest}"
      exit
    fi ;;
  restore)
    ref=${2:?Provide a trusted registry/repository@sha256:digest}
    [[ ${ref} =~ ^[^@]+/[^@]+@sha256:[a-f0-9]{64}$ ]] || exit 2
    docker pull --platform linux/amd64 "${ref}" >&2
    id=$(docker image inspect --format '{{.Id}}' "${ref}")
    check "${id}"
    docker tag "${id}" "${tag}" ;;
  *) echo "Usage: image.sh build | publish REPOSITORY | restore REF@sha256:DIGEST" >&2; exit 2 ;;
esac
printf 'LAB_IMAGE=%s\nLAB_IMAGE_ID=%s\n' "${tag}" "${id}"
