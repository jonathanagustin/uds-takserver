#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# Deploy the slim UDS Core checkpoint. A tarball of this version in the cache
# directory skips the OCI pull. The first run pulls k3d-core-slim-dev.
#
# The pull comes from this repository's GHCR mirror of the checkpoint
# (.github/workflows/mirror-checkpoint.yaml copies it byte for byte, so the
# digest is the upstream one). When the mirror does not have the version,
# the pull falls back to the upstream Defense Unicorns registry.
#
#   SLIM_CORE_MIRROR=""   pull from upstream only
#   SLIM_K3D_EXTRA_ARGS   k3d arguments for the checkpoint's K3D_EXTRA_ARGS.
#                         Defaults to the CI setting below on a CI runner and
#                         to nothing elsewhere.
set -euo pipefail

# renovate: datasource=github-tags depName=defenseunicorns/uds-core versioning=semver
slim_core_version=1.20.0
# Index digest of each checkpoint version, checked before a pull. A version
# without an entry (a fresh Renovate bump) is pulled by tag with a warning;
# the mirror workflow prints the line to add here.
# 1.15.x are the upgrade-test baselines (tasks.yaml, tests/upgrade.sh).
declare -A slim_core_digests=(
  [1.15.0]=sha256:c1ec81725e623a926e5d13b4dc165d93ca4737267853470d60cb8f3e47009d9c
  [1.15.2]=sha256:28a50932b6924683148615d88a9a475c3e03367df1378342ee4419d2610d2237
  [1.16.0]=sha256:d47b4ef370fd0e1ca2d5976fb1bedc7132178784e9b7453b28ff228509bb1d51
  [1.16.1]=sha256:7e92dbc888a8181357d249f08f97de669f899a36c820ec39e8babd866203e76d
  [1.18.0]=sha256:6c10080c704c1cc4ee2391c70fb5dedb8b7935fc3437a0bf14b38cda79f45bcc
  [1.20.0]=sha256:57117bda99d839b554e367000e3f4042d782d4bcd70b28ddcfd50054e227cbc3
)
version="${SLIM_CORE_VERSION:-${slim_core_version}}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="${SLIM_PACKAGE_DIR:-${root}/.cache/k3d-core-slim-dev}"
upstream_repo="ghcr.io/defenseunicorns/dev/uds/checkpoints"
mirror_repo="${SLIM_CORE_MIRROR-ghcr.io/jonathanagustin/uds-takserver/checkpoints}"
want_digest="${slim_core_digests[${version}]:-}"

# A rejected current validation must not leave proof from an earlier invocation.
selection_args=()
if [[ "${INSTALL_RECEIPT_METADATA:-false}" == "true" && -n "${RUNNER_TEMP:-}" ]]; then
  if [[ -n "${GITHUB_ENV:-}" ]]; then
    echo "INSTALL_RECEIPT_CHECKPOINT_VALIDATED=false" >> "${GITHUB_ENV}" || true
  fi
  rm -f -- "${RUNNER_TEMP}/install-checkpoint-selection.json" || true
  selection_args=(--selection-output "${RUNNER_TEMP}/install-checkpoint-selection.json")
fi

mkdir -p "${out}"
# uds bundles zarf and does not leave ./zarf in the repo until a zarf
# command has already run. `uds zarf` is that command.
if [[ -x "${root}/zarf" ]]; then
  zarf=("${root}/zarf")
elif command -v zarf >/dev/null 2>&1; then
  zarf=(zarf)
elif command -v uds >/dev/null 2>&1; then
  zarf=(uds zarf)
else
  echo "zarf is not available. Run this from uds so the CLI is present." >&2
  exit 1
fi

shopt -s nullglob
# The version is part of the name. An older tarball in the same directory
# must not be deployed in its place.
files=("${out}"/zarf-package-k3d-core-slim-dev-*-"${version}".tar.zst)
# Pull from repo $1 when its tag has the pinned digest (or no digest is
# pinned). Returns 1 without pulling otherwise.
pull_from() {
  local ref="$1/k3d-core-slim-dev:${version}" digest
  if ! digest="$("${zarf[@]}" tools registry digest "${ref}" 2>/dev/null)"; then
    echo "${ref} is not available"
    return 1
  fi
  if [[ -n "${want_digest}" && "${digest}" != "${want_digest}" ]]; then
    echo "::warning::${ref} is ${digest}, not the pinned ${want_digest}"
    return 1
  fi
  [[ -n "${want_digest}" ]] || echo "::warning::No digest pinned for k3d-core-slim-dev ${version} in $0; pulling ${ref} (${digest}) by tag"
  echo "Pulling oci://${ref} (${digest})"
  # Bind the bytes to the digest checked above, including during a tag update.
  if ! "${zarf[@]}" package pull "oci://${ref%:*}@${digest}" --output-directory "${out}"; then
    return 1
  fi
  acquired_source="${ref%:*}"
  acquired_digest="${digest}"
}

acquired_source=""
acquired_digest=""
if [[ "${#files[@]}" -eq 0 ]]; then
  if [[ -z "${mirror_repo}" ]] || ! pull_from "${mirror_repo}"; then
    pull_from "${upstream_repo}"
  fi
  files=("${out}"/zarf-package-k3d-core-slim-dev-*-"${version}".tar.zst)
fi
shopt -u nullglob

if [[ "${#files[@]}" -eq 0 ]]; then
  echo "No k3d-core-slim-dev ${version} package in ${out}" >&2
  exit 1
fi
if [[ "${#files[@]}" -gt 1 ]]; then
  echo "More than one k3d-core-slim-dev ${version} package in ${out}:" >&2
  printf '  %s\n' "${files[@]}" >&2
  exit 1
fi

# Optional evidence never changes deployment or repulls an old cache entry.
# A caller may enable acquisition metadata for future non-authorizing receipts.
if [[ "${INSTALL_RECEIPT_METADATA:-false}" == "true" ]]; then
  archive_arch="${files[0]##*/zarf-package-k3d-core-slim-dev-}"
  archive_arch="${archive_arch%%-*}"
  identity_args=(--archive "${files[0]}" --version "${version}" --architecture "${archive_arch}")
  if [[ -n "${acquired_source}" ]]; then
    timeout 30s python3 "${root}/.github/scripts/checkpoint-identity.py" \
      "${identity_args[@]}" "${selection_args[@]}" --source "${acquired_source}" --digest "${acquired_digest}" \
      --registry-command "${zarf[@]}" || echo "Checkpoint acquisition identity omitted"
  else
    # No lookup of a mutable tag: retained evidence must match the cached bytes.
    timeout 30s python3 "${root}/.github/scripts/checkpoint-identity.py" \
      "${identity_args[@]}" "${selection_args[@]}" --source "${upstream_repo}/k3d-core-slim-dev" \
      --digest "${want_digest}" || \
      timeout 30s python3 "${root}/.github/scripts/checkpoint-identity.py" \
        "${identity_args[@]}" "${selection_args[@]}" --source "${mirror_repo}/k3d-core-slim-dev" \
        --digest "${want_digest}" || echo "Checkpoint acquisition identity omitted"
  fi
fi

# On a CI runner, turn off the API server's datastore compaction. k3s keeps
# the cluster in SQLite (kine), and kine exits with "Transaction commit
# failed" when a compaction transaction outlives its 5s timeout. On a busy
# runner disk that happened about every other run, and the k3s restart takes
# the API server and the registry down mid-deploy. A CI cluster lives about
# an hour, so the uncompacted history stays small. A long-lived local cluster
# keeps the default 5m interval.
extra="${SLIM_K3D_EXTRA_ARGS-}"
if [[ -z "${SLIM_K3D_EXTRA_ARGS+x}" && ( "${GITHUB_ACTIONS:-}" == "true" || "${CI:-}" == "true" ) ]]; then
  extra="--k3s-arg=--kube-apiserver-arg=etcd-compaction-interval=0@server:*"
fi

# Run a command for at most $1 seconds and print what it wrote. `timeout` is not
# enough on a wedged runner: a process stuck in an uninterruptible kernel call
# (an `ss` waiting on a stalled netlink lock) ignores TERM and KILL, so
# `timeout` waits for it as long as the process lives. A runner did that after
# a failed deployment and the job sat 33 minutes. This starts the command in
# the background, stops waiting after the limit, and leaves it behind.
bounded() {
  local secs="$1" out pid i
  shift
  out="$(mktemp)"
  "$@" >"${out}" 2>&1 </dev/null &
  pid=$!
  disown "${pid}" 2>/dev/null || true
  for ((i = 0; i < secs * 5; i++)); do
    kill -0 "${pid}" 2>/dev/null || break
    sleep 0.2
  done
  if kill -0 "${pid}" 2>/dev/null; then
    kill -KILL "${pid}" 2>/dev/null || true
    echo "(no answer after ${secs}s; left behind)"
  fi
  cat "${out}"
  rm -f "${out}"
  return 0
}

list_https_listeners() {
  sudo -n ss -H -ltnp 'sport = :443' 2>/dev/null || ss -H -ltnp 'sport = :443'
}

report_ci_https_listener() {
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]] && command -v ss >/dev/null 2>&1; then
    echo "Host TCP 443 listeners ($1):"
    bounded 8 list_https_listeners
  fi
}

# Why the cluster did not become ready, for a failed deployment on a CI runner.
# Every command is time-limited, because the node may be wedged, and the output
# goes through the redactor before it is filtered. It records only: which pods
# are not running, what ztunnel's pod and log say, how many inotify instances the
# whole VM holds (the kernel limit is shared by every process on it), and the
# kernel's own warnings.
cluster_state_body() {
  local filter="${root}/.github/scripts/redact-then-filter.sh"
  local kubectl=(timeout -k 5s 25s "${zarf[@]}" tools kubectl)
  echo "Cluster state (${1}):"
  "${kubectl[@]}" get pods -A -o wide 2>&1 |
    "${filter}" --grep-v ' Running | Completed ' --tail 40 || true
  echo "ztunnel pod (${1}):"
  "${kubectl[@]}" -n istio-system describe pod -l app=ztunnel 2>&1 |
    "${filter}" --ignore-case --grep 'state:|reason:|message:|ready:|restart count|warning|failed|back-off|error' --tail 60 || true
  echo "ztunnel log (${1}):"
  "${kubectl[@]}" -n istio-system logs -l app=ztunnel --tail=-1 --all-containers --prefix 2>&1 |
    "${filter}" --ignore-case --grep 'error|warn|fail|inotify|too many|denied|timeout|ready' --tail 40 || true
  echo "inotify instances held on this VM: $(timeout 10s bash -c "find /proc/[0-9]*/fd -lname 'anon_inode:inotify' 2>/dev/null | wc -l" || echo unknown)" \
    "of max_user_instances $(cat /proc/sys/fs/inotify/max_user_instances 2>/dev/null || echo unknown)," \
    "max_user_watches $(cat /proc/sys/fs/inotify/max_user_watches 2>/dev/null || echo unknown)"
  echo "kernel warnings and errors (${1}):"
  timeout -k 5s 10s sudo -n dmesg --level=err,warn 2>&1 | "${filter}" --tail 30 || true
}

# The whole report has a limit, because any command in it can block on a
# wedged node.
report_ci_cluster_state() {
  [[ "${GITHUB_ACTIONS:-}" == "true" ]] || return 0
  bounded 150 cluster_state_body "$1"
}

echo "Deploying ${files[0]}"
report_ci_https_listener "before Slim Core deployment"
# A runner that already has a listener on port 443 (outbound-proxy on
# 127.0.0.2) cannot take k3d's 0.0.0.0:443 mapping. Publish the checkpoint's 80
# and 443 on 127.0.0.1 only, which does not collide with it (issue #928).
if [[ "${GITHUB_ACTIONS:-}" == "true" ]] && command -v ss >/dev/null 2>&1 \
  && bounded 8 list_https_listeners | grep -q LISTEN; then
  shim_dir="$("${root}/.github/scripts/k3d-loopback-shim.sh")"
  export PATH="${shim_dir}:${PATH}"
  echo "Port 443 has a listener on this runner: k3d publishes ports 80 and 443 on 127.0.0.1 only (shim in ${shim_dir})."
fi
deploy_args=()
if [[ -n "${extra}" ]]; then
  echo "K3D_EXTRA_ARGS=${extra}"
  deploy_args+=(--set-variables "K3D_EXTRA_ARGS=${extra}")
fi
# Bash 3.2 with nounset requires the guarded expansion when the array is empty.
if "${zarf[@]}" package deploy "${files[0]}" --confirm --features values=true ${deploy_args[@]+"${deploy_args[@]}"}; then
  :
else
  deploy_status=$?
  report_ci_https_listener "after Slim Core deployment failure"
  report_ci_cluster_state "after Slim Core deployment failure"
  exit "${deploy_status}"
fi
if [[ -n "${extra}" ]] && command -v docker >/dev/null 2>&1; then
  server="$(docker ps --filter name=k3d- --filter name=server-0 --format '{{.Names}}')"
  if [[ -n "${server}" ]]; then
    echo "${server} k3s arguments:"
    docker inspect "${server}" --format '{{join .Args " "}}' || true
  fi
fi
