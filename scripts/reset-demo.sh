#!/usr/bin/env bash
# Put the demo back to its starting point after a run.
#
#   scripts/reset-demo.sh
#
# 1. Force-pushes main back to the tag `demo-start`, which undoes every
#    pull request merged during the demo. The demo/* branches are not
#    touched, so you can open the same pull requests again.
# 2. Tells Argo CD to re-read Git, and syncs the production apps (they
#    never sync by themselves) so production is emptied again.
# 3. Waits until every Argo CD app is Synced and Healthy.
#
# Needs push rights on the GitHub repo and kubectl access to the cluster.
set -euo pipefail
cd "$(dirname "$0")/.."

git fetch -q origin --tags --force
git push --force origin 'demo-start^{commit}:refs/heads/main'
git checkout -q main && git reset -q --hard origin/main 2>/dev/null || true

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
echo; echo "Shop URLs (also warms them up):"
"$(dirname "$0")/urls.sh"
