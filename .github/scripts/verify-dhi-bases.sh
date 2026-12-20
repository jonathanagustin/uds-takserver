#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# Verify that every Docker Hardened Images base the container Dockerfiles pin by
# digest carries a signature that verifies against Docker's published DHI key
# (issue #1137).
#
# The signature is an OCI referrer of type application/vnd.dev.cosign.artifact.sig.v1+json
# on the pinned digest, so cosign has to look at referrers (--experimental-oci11);
# without it `cosign verify` answers "no signatures found". DHI signatures are
# not always in the public Rekor log, hence --insecure-ignore-tlog: the check is
# against Docker's key, which is committed in .github/dhi and was fetched from
# https://registry.scout.docker.com/keyring/dhi/latest.pub.
#
# For each pinned reference the check also requires that the signed payload names
# the digest that is pinned and a repository under index.docker.io/dhi/, so a
# signature made for another image cannot stand in for this one.
#
# Needs `docker login dhi.io` and cosign. Environment: DHI_KEY (default
# .github/dhi/keyring-latest.pub), DHI_SEARCH_DIR (default .github/container-and-chart).
set -euo pipefail

key="${DHI_KEY:-.github/dhi/keyring-latest.pub}"
search="${DHI_SEARCH_DIR:-.github/container-and-chart}"

mapfile -t refs < <(grep -rhoE --include='Dockerfile*' 'dhi\.io/[A-Za-z0-9._/-]+:[A-Za-z0-9._-]+@sha256:[a-f0-9]{64}' "${search}" | sort -u)
if [[ "${#refs[@]}" -eq 0 ]]; then
  echo "No dhi.io reference pinned by digest under ${search}; refusing to pass on nothing." >&2
  exit 1
fi

failed=0
for ref in "${refs[@]}"; do
  digest="sha256:${ref##*@sha256:}"
  repo="${ref%%:*}"
  if ! out="$(cosign verify --key "${key}" --insecure-ignore-tlog=true --experimental-oci11=true "${ref}" 2>/dev/null)"; then
    echo "NOT VERIFIED ${ref}: cosign found no signature that verifies against ${key}" >&2
    failed=$((failed + 1))
    continue
  fi
  if ! jq -e --arg d "${digest}" --arg expected "index.docker.io/dhi/${repo#dhi.io/}" \
      'type == "array" and length > 0 and all(.[]; .critical.image."docker-manifest-digest" == $d and (.critical.identity."docker-reference" == $expected))' \
      <<< "${out}" > /dev/null; then
    echo "NOT VERIFIED ${ref}: the signed payload does not name ${digest} for ${repo}" >&2
    failed=$((failed + 1))
    continue
  fi
  echo "Verified ${repo}@${digest} (signed as $(jq -r '.[0].critical.identity."docker-reference"' <<< "${out}"))"
done

if [[ "${failed}" -ne 0 ]]; then
  echo "${failed} of ${#refs[@]} pinned DHI references did not verify." >&2
  exit 1
fi
echo "All ${#refs[@]} pinned DHI references verify against ${key}."
