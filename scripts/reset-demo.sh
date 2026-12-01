#!/usr/bin/env bash
# Put the demo back to its starting point after a run.
#
#   scripts/reset-demo.sh [--keep-branches]
#
# 1. Adds one commit on top of main that makes main's files equal to the
#    branch `demo-baseline` again. Nothing is force-pushed; the history
#    of the demo run stays visible.
# 2. Deletes the scene-* branches that scripts/scene.sh pushed (unless
#    --keep-branches).
# 3. Tells Argo CD to re-read Git, and syncs the production apps (they
#    never sync by themselves) so production is emptied again.
# 4. Waits until every Argo CD app is Synced and Healthy, then wakes the shops.
#
# Needs push rights on the GitHub repo and kubectl access to the cluster.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
cd "$REPO_ROOT"

keep_branches=false
[ "${1:-}" = "--keep-branches" ] && keep_branches=true

git fetch -q origin main demo-baseline
base_tree=$(git rev-parse 'origin/demo-baseline^{tree}')
if [ "$(git rev-parse 'origin/main^{tree}')" = "$base_tree" ]; then
  echo "main already matches demo-baseline"
else
  name=$(git config user.name) email=$(git config user.email)
  c=$(git commit-tree "$base_tree" -p origin/main \
        -m "chore: reset the demo to its starting point" -m "Signed-off-by: $name <$email>")
  git push -q origin "$c:refs/heads/main"
  echo "main reset to the demo-baseline files ($(git rev-parse --short "$c"))"
fi
if [ "$(git rev-parse --abbrev-ref HEAD)" = main ] && [ -z "$(git status --porcelain)" ]; then
  git merge -q --ff-only origin/main 2>/dev/null || git fetch -q origin main
fi

if ! $keep_branches; then
  for b in $(git ls-remote --heads origin 'scene-*' | sed 's#.*refs/heads/##'); do
    git push -q origin --delete "$b" && echo "deleted branch $b"
    git branch -D "$b" >/dev/null 2>&1 || true
  done
fi

for app in $(kubectl get applications -n argocd -o name); do
  kubectl annotate -n argocd "$app" argocd.argoproj.io/refresh=hard --overwrite >/dev/null
done
sleep 10
for app in $(kubectl get applications -n argocd -l layer=production -o name); do
  kubectl patch -n argocd "$app" --type merge \
    -p '{"operation":{"initiatedBy":{"username":"reset-demo"},"sync":{"prune":true}}}' >/dev/null
done

echo "Waiting for Argo CD apps to be Synced and Healthy (up to 15 min)..."
deadline=$((SECONDS + 900))
while :; do
  bad=$(kubectl get applications -n argocd -o jsonpath='{range .items[*]}{.metadata.name}={.status.sync.status}/{.status.health.status}{"\n"}{end}' | grep -v '=Synced/Healthy' || true)
  [ -z "$bad" ] && break
  if [ $SECONDS -gt $deadline ]; then echo "Still not ready:"; echo "$bad"; exit 1; fi
  sleep 15
done
kubectl get applications -n argocd
echo; echo "Shop URLs (this also wakes them up):"
"$(dirname "$0")/urls.sh"
