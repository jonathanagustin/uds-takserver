#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
# act 0.2.99 cannot parse queue or the four newer Scorecard permissions.
# Only use these temporary copies to list jobs. Never execute them.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
preview=$(mktemp -d)
trap 'rm -rf -- "${preview}"' EXIT
for file in .github/workflows/*.yaml; do
  sed -E '/^ +queue: max$/d; /^ +(artifact-metadata|code-quality|drives|vulnerability-alerts): read$/d' \
    "${file}" > "${preview}/${file##*/}"
done
act --list --workflows "${preview}"
