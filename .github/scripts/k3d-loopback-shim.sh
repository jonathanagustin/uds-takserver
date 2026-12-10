#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# Write a `k3d` wrapper into a new directory and print that directory.
#
# The UDS Core checkpoint creates its cluster with `-p "443:443@server:*"` and
# `-p "80:80@server:*"`, which k3d publishes on 0.0.0.0. Some hosted runners
# already run `outbound-proxy` on 127.0.0.2:443, and Docker cannot bind
# 0.0.0.0:443 next to it, so `k3d cluster create` fails in seconds (issue #928).
# Putting this directory first in PATH makes those two mappings loopback-only
# (127.0.0.1:443 and 127.0.0.1:80), which does not collide with 127.0.0.2. Every
# other argument is passed through unchanged, and the real k3d is run.
#
# Everything the tests and the runner reach on port 443 goes through 127.0.0.1,
# so nothing that worked on 0.0.0.0 stops working. Use it only on a runner whose
# port 443 is taken, so a healthy runner is not changed.
set -euo pipefail

dir="$(mktemp -d)"
# The real k3d is found when the wrapper runs, with this directory removed from PATH.
cat > "${dir}/k3d" <<'SHIM'
#!/usr/bin/env bash
set -euo pipefail
self="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
real="$(PATH="$(printf '%s' "${PATH}" | tr ':' '\n' | grep -vxF "${self}" | paste -sd: -)" command -v k3d)"
args=()
for arg in "$@"; do
  case "${arg}" in
    "443:443@server:*") arg="127.0.0.1:443:443@server:*" ;;
    "80:80@server:*") arg="127.0.0.1:80:80@server:*" ;;
    *) ;;
  esac
  args+=("${arg}")
done
exec "${real}" "${args[@]}"
SHIM
chmod 0755 "${dir}/k3d"
printf '%s\n' "${dir}"
