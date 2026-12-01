#!/usr/bin/env bash
# Prepare one live demo scene.
#
#   scripts/scene.sh <1-7>
#
#   1  sandbox: change the frontend banner (no release step)
#   2  retail: change the frontend, cut a release, bind it to development
#   3  retail: promote to production (with production-only overrides)
#   4  drift: edit a ReleaseBinding and a Deployment by hand (kubectl)
#   5  rollback: revert the scene 2 merge
#   6  onboard the outlet team (new namespace + AppProject)
#   7  guardrails: the retail team tries to add an Environment
#
# Every scene except 4 makes a fresh branch from origin/main, commits the
# change, pushes it, and prints the link to open the pull request.
# scripts/reset-demo.sh undoes all of it.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
cd "$REPO_ROOT"

n=${1:?usage: scene.sh <1-7>}
ns=acme-retail
p=namespaces/$ns/projects/online-boutique
slug=$(git remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')

start() {
  [ -z "$(git status --porcelain)" ] || die "commit or stash your local changes first"
  git fetch -q origin main
  branch="scene-$n-$(date +%H%M%S)"
  back=$(git rev-parse --abbrev-ref HEAD)
  git checkout -q -b "$branch" origin/main
}
finish() {
  git add -A
  git commit -q -s -m "$1"
  git push -q -u origin "$branch"
  git checkout -q "$back"
  echo
  echo "Branch $branch pushed. Open the pull request:"
  echo "  https://github.com/$slug/compare/main...$branch?expand=1"
}

case $n in
1)
  start
  yq -i '(.spec.container.env[] | select(.key == "FRONTEND_MESSAGE") | .value) = "Hello from the sandbox! Git -> Argo CD -> OpenChoreo, no release step"' \
    namespaces/acme-sandbox/projects/online-boutique/components/frontend/workload.yaml
  finish "feat(sandbox): new banner on the frontend"
  ;;
2)
  start
  yq -i '(.spec.container.env[] | select(.key == "CYMBAL_BRANDING") | .value) = "true"' "$p/components/frontend/workload.yaml"
  echo "+ scripts/cut-release.sh $ns online-boutique frontend"
  scripts/cut-release.sh "$ns" online-boutique frontend
  echo "+ scripts/promote.sh $ns online-boutique development frontend"
  scripts/promote.sh "$ns" online-boutique development frontend
  finish "feat(retail): Cymbal branding, release frontend to development"
  ;;
3)
  start
  echo "+ scripts/promote.sh $ns online-boutique production"
  scripts/promote.sh "$ns" online-boutique production
  for c in frontend cart; do
    f=$p/components/$c/release-bindings/$c-production.yaml
    yq -i '.spec.componentTypeEnvironmentConfigs = {"resources": {"requests": {"cpu": "50m", "memory": "128Mi"}, "limits": {"cpu": "1", "memory": "512Mi"}}}' "$f"
    yq -i '.spec.componentTypeEnvironmentConfigs headComment = "Production gets more CPU and memory than the namespace defaults."' "$f"
  done
  finish "feat(retail): promote online-boutique to production"
  ;;
4)
  echo "+ remove the staging banner from the ReleaseBinding (Argo CD will put it back)"
  kubectl patch releasebinding frontend-staging -n "$ns" --type json -p '[{"op":"remove","path":"/spec/workloadOverrides"}]'
  t=$SECONDS
  until [ -n "$(kubectl get releasebinding frontend-staging -n "$ns" -o jsonpath='{.spec.workloadOverrides}')" ]; do sleep 1; done
  echo "  Argo CD restored it after $((SECONDS - t))s"
  dpns=$(kubectl get ns -o name | grep "dp-$ns-online-boutiq-staging" | cut -d/ -f2)
  deploy=$(kubectl get deploy -n "$dpns" -o name | grep frontend)
  echo "+ scale $deploy to 0 in $dpns (OpenChoreo will put it back)"
  kubectl scale -n "$dpns" "$deploy" --replicas=0
  t=$SECONDS
  until [ "$(kubectl get -n "$dpns" "$deploy" -o jsonpath='{.spec.replicas}')" = "1" ]; do sleep 1; done
  echo "  OpenChoreo restored it after $((SECONDS - t))s"
  ;;
5)
  start
  c=$(git log origin/main --format='%H %s' | grep -m1 -E 'scene-2-|Cymbal branding' | cut -d' ' -f1 || true)
  [ -n "$c" ] || die "no scene 2 change found on main"
  if [ "$(git rev-list --parents -n1 "$c" | wc -w)" -gt 2 ]; then
    git revert --no-edit -m 1 "$c" >/dev/null
  else
    git revert --no-edit "$c" >/dev/null
  fi
  git reset -q --soft HEAD~1
  finish "revert: roll the retail frontend back to its previous release"
  ;;
6)
  start
  mkdir -p namespaces/acme-outlet
  cp -r demo-assets/acme-outlet/platform namespaces/acme-outlet/
  cp demo-assets/team-acme-outlet.yaml argocd/config/projects/
  finish "feat: onboard the outlet team (namespace acme-outlet)"
  ;;
7)
  start
  mkdir -p "$p/extras"
  cat > "$p/extras/qa-environment.yaml" <<'EOF'
# The retail team tries to add its own "qa" environment from the app
# folder. Environments belong to the platform team, so Argo CD refuses
# to sync this file: Environment is not on the team-acme-retail
# AppProject's allow list.
apiVersion: openchoreo.dev/v1alpha1
kind: Environment
metadata:
  name: qa
  namespace: acme-retail
spec:
  dataPlaneRef:
    kind: ClusterDataPlane
    name: default
  isProduction: false
EOF
  finish "feat(retail): add a qa environment"
  ;;
*) die "unknown scene $n (use 1-7)" ;;
esac
