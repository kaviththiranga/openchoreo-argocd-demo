#!/usr/bin/env bash
# Write ReleaseBindings that deploy a project to an environment.
#
#   scripts/promote.sh <namespace> <project> <environment> [component]
#
# - For the first environment of the pipeline, each component is bound to
#   its newest ComponentRelease.
# - For later environments, each component gets the release that runs in
#   the environment before it (from the DeploymentPipeline), which is
#   what "promote" means.
# It also adds the project-level and resource-level bindings for that
# environment if they are missing. Commit the result and open a PR.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

usage="usage: promote.sh <namespace> <project> <environment> [component]"
ns=${1:?$usage}; project=${2:?$usage}; env=${3:?$usage}; component=${4:-}
pdir="$REPO_ROOT/namespaces/$ns/projects/$project"
[ -f "$pdir/project.yaml" ] || die "no project at ${pdir#$REPO_ROOT/}"
pipeline=$(pipeline_of "$ns" "$project")

args=(releasebinding generate --project "$project" --target-env "$env" --use-pipeline "$pipeline")
[ -n "$component" ] && args+=(--component "$component")
run_occ_fs "$ns" "${args[@]}"

# Project-level binding: OpenChoreo creates the per-environment cell
# namespace from it. projectRelease is left out on purpose; the Project
# controller fills it in.
f="$pdir/release-bindings/$project-$env.yaml"
if [ -z "$component" ] && [ ! -f "$f" ]; then
  mkdir -p "$(dirname "$f")"
  cat > "$f" <<YAML
apiVersion: openchoreo.dev/v1alpha1
kind: ProjectReleaseBinding
metadata:
  name: $project-$env
  namespace: $ns
  annotations:
    # Sync before the component bindings (wave 0), so OpenChoreo has
    # created the environment's cell namespace by the time they arrive.
    argocd.argoproj.io/sync-wave: "-1"
  labels:
    openchoreo.dev/project: $project
    openchoreo.dev/environment: $env
spec:
  owner:
    projectName: $project
  environment: $env
YAML
  echo "Generated: ${f#$REPO_ROOT/}"
fi

# Resource-level bindings: reuse the ResourceRelease of an existing
# binding of the same resource (resource releases are created by the
# OpenChoreo Resource controller and are not stored in Git).
if [ -z "$component" ] && [ -d "$pdir/resources" ]; then
  for rdir in "$pdir"/resources/*; do
    r=$(basename "$rdir"); f="$rdir/release-bindings/$r-$env.yaml"
    [ -f "$f" ] && continue
    src=$(ls "$rdir"/release-bindings/*.yaml 2>/dev/null | head -1 || true)
    [ -n "$src" ] || { echo "warning: no binding to copy for resource $r; create ${f#$REPO_ROOT/} by hand" >&2; continue; }
    yq ".metadata.name = \"$r-$env\" | .spec.environment = \"$env\"" "$src" > "$f"
    echo "Generated: ${f#$REPO_ROOT/}"
  done
fi
