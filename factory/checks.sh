#!/usr/bin/env bash
# The repo's checks. Exit 0 only when the branch is fit to review.
#
# The gate runs this script from the main checkout with the job's worktree as
# the working directory. Keep it fast, deterministic and non-interactive: no
# watch modes, no prompts, nothing that rewrites files.
#
# Mirrors the `test` job in .github/workflows/docker-build.yml: npm ci
# --ignore-scripts, npm run lint (eslint + prettier --check per workspace),
# npm test (jest per workspace).
#
# Left out, and left to CI's `build` job: the Docker image build, which also
# runs `npm run build --filter=web --filter=api`. The build is not run here
# because main's package-lock.json lacks esbuild's platform packages for some
# machines (only @esbuild/darwin-arm64 is locked), so a clean `npm ci` can't
# build the API everywhere. Add `npm run build -- --filter=web --filter=api`
# here once the lockfile is regenerated on main.
set -euo pipefail

export CI=1 TURBO_UI=false TURBO_TELEMETRY_DISABLED=1 NO_COLOR=1

npm ci --ignore-scripts --no-audit --no-fund
npm run lint
npm test
