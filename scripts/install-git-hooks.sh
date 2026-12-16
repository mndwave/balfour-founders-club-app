#!/usr/bin/env bash
# Point this repo's git hooks at the tracked scripts/git-hooks/ (idempotent; re-run after a fresh clone).
set -euo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"
chmod +x scripts/git-hooks/*
git config core.hooksPath scripts/git-hooks
echo "core.hooksPath = $(git config --get core.hooksPath)"
