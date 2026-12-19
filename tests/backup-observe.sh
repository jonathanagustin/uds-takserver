# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
# shellcheck shell=bash
# Sourced by backup-restore.sh. This is a runner-side comparison with the
# Zarf agent's in-cluster request. Never record namespace data or CLI errors.
backup_sample() {
  local started elapsed outcome resource line pressure=""
  started="$(date -u +%s%3N)"
  if k get --raw /api/v1/namespaces/velero --request-timeout=4s >/dev/null 2>&1; then
    outcome=ok
  else
    outcome=failed
  fi
  elapsed=$(( $(date -u +%s%3N) - started ))
  for resource in cpu memory io; do
    if [[ -r /proc/pressure/${resource} ]] && read -r line < "/proc/pressure/${resource}" &&
      [[ "${line}" =~ ^some[[:space:]]avg10=([0-9.]+) ]]; then
      pressure+=" ${resource}_some_avg10=${BASH_REMATCH[1]}"
    fi
  done
  say "runner namespace GET start_ms=${started} result=${outcome} elapsed_ms=${elapsed}${pressure}"
}

observe_backup() {
  local _
  # Bound sampling independently of the Velero gate, even on interruption.
  for _ in {1..36}; do
    [[ -d "$1" ]] || return 0
    backup_sample
    sleep 5
  done
}
