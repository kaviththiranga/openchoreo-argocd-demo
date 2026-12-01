#!/usr/bin/env bash
# Cut ComponentReleases for every component whose Component, Workload or
# ComponentType changed since its last release. Unchanged ones are skipped.
#
#   scripts/cut-release.sh <namespace> <project> [component]
#
# A ComponentRelease is an immutable snapshot. Commit the new files, then
# run promote.sh to bind them to an environment.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

ns=${1:?usage: cut-release.sh <namespace> <project> [component]}
project=${2:?usage: cut-release.sh <namespace> <project> [component]}
component=${3:-}

args=(componentrelease generate --namespace "$ns" --project "$project")
[ -n "$component" ] && args+=(--component "$component")
run_occ_fs "$ns" "${args[@]}"
