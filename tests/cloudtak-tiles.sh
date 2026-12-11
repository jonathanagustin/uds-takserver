#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# Checks CloudTAK's tile server (tasks/pmtiles, run from the cloudtak image):
# the pod is up and not root, it reaches the CloudTAK API on the allowed path,
# and its host on the tenant gateway answers. With the file store it also
# fetches a real tile from a PMTiles archive it stores (see the end).
#
# Skips when the tile server is not deployed (tiles.enabled is false).
set -euo pipefail

k() { uds zarf tools kubectl "$@"; }

if ! k get deployment cloudtak-tiles -n cloudtak >/dev/null 2>&1; then
  echo "The CloudTAK tile server is not deployed. Skipping."
  exit 0
fi

dump() {
  k get pods,svc -n cloudtak -o wide || true
  k logs -n cloudtak deploy/cloudtak-tiles --tail 40 || true
}
trap dump ERR

k rollout status deployment/cloudtak-tiles -n cloudtak --timeout=300s

uid="$(k get pods -n cloudtak -l app=cloudtak-tiles -o jsonpath='{.items[0].spec.securityContext.runAsUser}')"
if [[ "${uid}" == "0" || -z "${uid}" ]]; then
  echo "The tile server pod must not run as root (runAsUser=${uid})" >&2
  exit 1
fi

# The tile server asks the CloudTAK API for a basemap's definition. Any HTTP
# answer from the API Service proves the Service, the Package's egress rule and
# the ingress rule on CloudTAK; a refused or timed-out connection does not.
# $1 is expanded by the shell inside the container, not by this one.
# shellcheck disable=SC2016
k exec -n cloudtak deploy/cloudtak-tiles -c tiles -- \
  node --input-type=module -e '
const res = await fetch("http://cloudtak:5000/api", { signal: AbortSignal.timeout(10000) });
if (res.status >= 500) throw new Error("the CloudTAK API answered " + res.status);
console.log("tile server -> CloudTAK API: HTTP " + res.status);
'

# The host on the tenant gateway. Any HTTP status, even 404 for the path, shows
# the route and the certificate work; a failed handshake or no route does not.
domain="$(k get package cloudtak -n cloudtak -o jsonpath='{.spec.network.expose[?(@.service=="cloudtak-tiles")].host}')"
if [[ -z "${domain}" ]]; then
  echo "Package cloudtak has no expose entry for the tile server" >&2
  exit 1
fi
host="${domain}.${UDS_DOMAIN:-uds.dev}"
code="$(curl -k -sS --max-time 20 -o /dev/null -w '%{http_code}' \
  --resolve "${host}:443:127.0.0.1" "https://${host}/")"
if [[ "${code}" == "000" || "${code}" == 5* ]]; then
  echo "https://${host}/ answered HTTP ${code}" >&2
  exit 1
fi
echo "tile server host ${host}: HTTP ${code}"

# Fetches a real tile: stores a one-tile PMTiles archive in the file store and
# asks the tile server for it with a signed token. Needs the file store. It
# passed on its first hosted run (amd64, arm64, air-gap), so a failure fails the
# test; set CLOUDTAK_TILES_FETCH_STRICT=false to only warn while debugging.
if k get statefulset cloudtak-garage -n cloudtak >/dev/null 2>&1; then
  if ! k exec -i -n cloudtak deploy/cloudtak-tiles -c tiles -- \
      node --input-type=module - < "$(dirname "${BASH_SOURCE[0]}")/cloudtak-tiles-fetch.mjs"; then
    echo "::warning::The tile fetch through the file store failed (see the output above)"
    if [[ "${CLOUDTAK_TILES_FETCH_STRICT:-true}" == "true" ]]; then
      exit 1
    fi
  fi
else
  echo "The file store is not deployed. Skipping the tile fetch."
fi
