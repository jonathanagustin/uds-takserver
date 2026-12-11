#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# Report-only (#419): for each install scenario of a main push, download the
# pull request run's signed receipt and the push's prospective snapshot, run
# install-reuse-shadow.py, then install-reuse-decide.py on the set. Nothing is
# skipped or enabled; every failure is recorded and the script exits 0.
#
# Usage: install-reuse-report-shadow.sh REPORT_JSON OUTPUT_DIR
# Environment: GITHUB_REPOSITORY, PUSH_SHA, PUSH_RUN_ID, GH_TOKEN
set -uo pipefail

report="${1:?report json}"
out="${2:?output dir}"
repo="${GITHUB_REPOSITORY:?}"
sha="${PUSH_SHA:?}"
push_run="${PUSH_RUN_ID:?}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mkdir -p "${out}"
out="$(cd "${out}" && pwd)"
report="$(cd "$(dirname "${report}")" && pwd)/$(basename "${report}")"

pr="$(jq -r '.pull_request // empty' "${report}")"
pr_run="$(jq -r '.pr_run // empty' "${report}")"
sets=()
errors='{}'

note() { errors="$(jq -c --arg k "$1" --arg v "$2" '. + {($k): $v}' <<<"${errors}")"; }

# key (as in the report) : artifact part
for pair in "amd64:X64-online" "amd64-airgap:X64-airgap" "arm64:ARM64-online"; do
  key="${pair%%:*}"
  part="${pair#*:}"
  dir="${out}/${key}"
  mkdir -p "${dir}/receipt" "${dir}/prospective"
  if [[ -z "${pr}" || -z "${pr_run}" ]]; then note "${key}" "no-pull-request-run"; continue; fi
  receipt_art="$(jq -r --arg p "install-receipt-${part}-" '[.pr_receipts[]? | select(startswith($p))][0] // empty' "${report}")"
  prospective_art="$(jq -r --arg p "install-prospective-${part}-" '[.push_prospective[]? | select(startswith($p))][0] // empty' "${report}")"
  runner="$(jq -r --arg k "${key}" '.push_install[$k].runner[0]? // empty' "${report}")"
  if [[ -z "${receipt_art}" ]]; then note "${key}" "receipt-artifact-missing"; continue; fi
  if [[ -z "${prospective_art}" ]]; then note "${key}" "prospective-artifact-missing"; continue; fi
  if [[ -z "${runner}" ]]; then note "${key}" "push-runner-label-missing"; continue; fi
  if ! gh run download "${pr_run}" -R "${repo}" -n "${receipt_art}" -D "${dir}/receipt" >/dev/null 2>&1; then
    note "${key}" "receipt-download-failed"; continue
  fi
  if ! gh run download "${push_run}" -R "${repo}" -n "${prospective_art}" -D "${dir}/prospective" >/dev/null 2>&1; then
    note "${key}" "prospective-download-failed"; continue
  fi
  receipt="$(find "${dir}/receipt" -maxdepth 1 -name 'install-receipt-*.json' | head -n 1)"
  snapshot="${dir}/prospective/install-prospective.json"
  if [[ -z "${receipt}" || ! -s "${snapshot}" ]]; then note "${key}" "artifact-content-missing"; continue; fi
  if ! (cd "${dir}/receipt" && gh attestation download "${receipt}" -R "${repo}" >/dev/null 2>"${dir}/gh.err"); then
    note "${key}" "bundle-download-failed: $(head -c 160 "${dir}/gh.err" | tr '\n' ' ')"; continue
  fi
  bundle="$(find "${dir}/receipt" -maxdepth 1 -name '*.jsonl' | head -n 1)"
  if [[ -z "${bundle}" ]]; then note "${key}" "bundle-missing"; continue; fi
  result="${out}/shadow-${key}.json"
  if ! (cd "${root}" && python3 -B .github/scripts/install-reuse-shadow.py \
        --receipt "${receipt}" --bundle "${bundle}" --pr "${pr}" --target "${sha}" \
        --policy-ref "${sha}" --prospective "${snapshot}" --expected-runner "${runner}") \
        >"${result}" 2>/dev/null; then
    note "${key}" "shadow-failed"; continue
  fi
  if ! jq -e . "${result}" >/dev/null 2>&1; then note "${key}" "shadow-output-invalid"; continue; fi
  sets+=("${result}")
done

decision='{"decision":"execute-fresh","blockers":["no-scenario-evidence"]}'
if ((${#sets[@]} > 0)); then
  decision="$(cd "${root}" && EVENT_NAME=push GITHUB_REF=refs/heads/main GITHUB_SHA="${sha}" \
    python3 -B .github/scripts/install-reuse-decide.py --scenario-set "${sets[@]}" 2>/dev/null)" ||
    decision='{"decision":"execute-fresh","blockers":["decide-failed"]}'
  jq -e . <<<"${decision}" >/dev/null 2>&1 || decision='{"decision":"execute-fresh","blockers":["decide-output-invalid"]}'
fi

# The runner image and kernel are not in the receipt; the report compares them
# from each job's annotation. Any scenario that is not equal, or any missing
# comparison, blocks (the decision script itself does not know about it).
image_blockers="$(jq -c '
  (.runner_image_comparison // {}) as $c
  | if ($c | length) == 0 then ["runner-image-unknown"]
    elif ([$c[] | select(.equal != true)] | length) > 0 then ["runner-image-differs"]
    else [] end' "${report}" 2>/dev/null || echo '["runner-image-unknown"]')"
decision="$(jq -c --argjson extra "${image_blockers}" \
  '.blockers = ((.blockers // []) + $extra | unique) | .decision = "execute-fresh"' <<<"${decision}" 2>/dev/null || echo "${decision}")"

shadows='[]'
for file in "${sets[@]}"; do
  shadows="$(jq -c --slurpfile s "${file}" '. + $s' <<<"${shadows}")"
done
jq -n -S --argjson decision "${decision}" --argjson shadows "${shadows}" --argjson errors "${errors}" \
  '{mode: "report-only", reuse_authorized: false, decision: $decision, scenarios: $shadows, scenario_errors: $errors}' \
  >"${out}/reuse-report.json"
cat "${out}/reuse-report.json"
exit 0
