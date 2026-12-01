#!/usr/bin/env bash
# Print the shop URL of every demo environment and wake each shop up.
# The first request after a start is slow (the .NET cart service warms
# up), so run this a few minutes before you present.
#
#   scripts/urls.sh            # gateway on localhost:19080 (laptop tunnel)
#   GATEWAY=100.124.193.110:19080 scripts/urls.sh   # call the gateway directly
set -euo pipefail
gw=${GATEWAY:-localhost:19080}
port=${gw##*:}
kubectl get httproute -A -o jsonpath='{range .items[*]}{.spec.hostnames[0]}{"\n"}{end}' \
  | grep -E '^http-frontend-.*-acme-' | sort | while read -r host; do
    code=$(curl -s -o /dev/null -m 30 -w '%{http_code}' -H "Host: $host" "http://$gw/" || true)
    printf '%-4s http://%s:%s/\n' "$code" "$host" "$port"
  done
