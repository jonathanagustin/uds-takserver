#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# Rerun the failed jobs of a finished run once, when at least one of them failed
# because its runner already had a listener on host port 443 (issue #928):
#
#   failed to bind host port for 0.0.0.0:443 ... address already in use
#
# That is a property of the runner the job landed on and a rerun gets another
# one. Nothing is decided from the log beyond one fixed string, the log is never
# executed or printed, and only the first attempt of a run is rerun, so a job
# that really fails still ends red after one more try.
#
# Environment: GH_TOKEN, GITHUB_REPOSITORY, RUN_ID.
set -euo pipefail

repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
run="${RUN_ID:?RUN_ID is required}"
signature='failed to bind host port for 0.0.0.0:443'

attempt="$(gh api "repos/${repo}/actions/runs/${run}" --jq .run_attempt)"
if [[ "${attempt}" != "1" ]]; then
  echo "Run ${run} is on attempt ${attempt}; not rerunning."
  exit 0
fi

mapfile -t failed < <(gh api "repos/${repo}/actions/runs/${run}/jobs?per_page=100" \
  --jq '.jobs[] | select(.conclusion == "failure") | .id')
if [[ "${#failed[@]}" -eq 0 ]]; then
  echo "Run ${run} has no failed job; nothing to rerun."
  exit 0
fi

for job in "${failed[@]}"; do
  # Read the whole log first. `grep -q` stops at the first match, which under
  # pipefail turns the closed pipe into a failure of the pipeline (the first
  # live run missed a conflict that way: the line was in the log).
  # A failed read must not look like "no conflict": say what happened to it.
  err="$(mktemp)"
  # gh refuses to print a response with terminal escape sequences unless told
  # to, and job logs have them (colour codes): without the flag every read was
  # empty and the workflow always answered "no conflict".
  log="$(gh api --allow-escape-sequences "repos/${repo}/actions/jobs/${job}/logs" 2>"${err}" || true)"
  echo "Job ${job}: read ${#log} characters of log$([[ -s "${err}" ]] && printf ', gh said: %s' "$(head -n 1 "${err}")")."
  rm -f "${err}"
  if grep -qF -- "${signature}" <<< "${log}"; then
    echo "Job ${job} failed on a port-443 conflict; rerunning the failed jobs of run ${run} once."
    gh api -X POST "repos/${repo}/actions/runs/${run}/rerun-failed-jobs"
    exit 0
  fi
done
echo "No failed job of run ${run} shows the port-443 conflict; not rerunning."
