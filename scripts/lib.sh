# Shared helpers for the scripts in this folder.

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

die() { echo "error: $*" >&2; exit 1; }

# run_occ_fs <namespace> <occ args...>
# Runs occ in file-system mode on a temporary copy that holds only
# platform-shared/ and one namespace, then copies new files back.
# Why the copy: occ 1.4.0-m.3 mixes namespaces that share a project
# name, and `occ releasebinding generate` takes the namespace from the
# current occ context, so we give it a throwaway context too.
run_occ_fs() {
  local ns=$1; shift
  [ -d "$REPO_ROOT/namespaces/$ns" ] || die "no such namespace folder: namespaces/$ns"
  command -v occ >/dev/null || die "occ CLI not found (https://openchoreo.dev/docs)"
  local work home
  work=$(mktemp -d); home=$(mktemp -d)
  trap 'rm -rf "$work" "$home"' RETURN
  mkdir -p "$work/namespaces" "$home/.openchoreo"
  cp -r "$REPO_ROOT/platform-shared" "$work/"
  cp -r "$REPO_ROOT/namespaces/$ns" "$work/namespaces/"
  cat > "$home/.openchoreo/config" <<CFG
currentContext: gitops
controlplanes: [{name: none, url: "http://localhost"}]
credentials: [{name: none}]
contexts: [{name: gitops, controlplane: none, credentials: none, namespace: $ns}]
CFG
  HOME=$home occ "$@" --mode file-system --root-dir "$work"
  cp -r "$work/namespaces/$ns/." "$REPO_ROOT/namespaces/$ns/"
}

# pipeline_of <namespace> <project>
pipeline_of() {
  yq '.spec.deploymentPipelineRef.name' "$REPO_ROOT/namespaces/$1/projects/$2/project.yaml"
}
