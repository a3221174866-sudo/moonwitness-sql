#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
moon version --all
moon fmt --check
moon check --target all --deny-warn
moon build --target all --release --deny-warn
moon test --target all --deny-warn
moon test --target all --release --deny-warn
moon run examples/basic --target native | sqlite3 -batch -bail :memory:
node --check web/app.js
node --check web/worker.js
node scripts/bundle.mjs
node scripts/check-bundle.mjs
node scripts/check-sqlite.mjs
moon package --list
