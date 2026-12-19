#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# The browser image provides npm but no longer includes Corepack.
set -euo pipefail
export HOME=/tmp
manager="$(node -p "require('./package.json').packageManager")"
if [[ ! ${manager} =~ ^pnpm@[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Expected an exact pnpm version in tests/package.json" >&2
  exit 1
fi
npx --yes "${manager}" install --frozen-lockfile
exec ./node_modules/.bin/playwright test "$@"
