#!/usr/bin/env bash
# Rotates the password in Vault, waits for the operator to sync it, restarts
# the workload and checks that it reads the new value.
set -euo pipefail

# shellcheck disable=SC1090,SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

cluster_ready

old_password="$(vault_cli kv get -field=password secret/demo/db)"
old_username="$(vault_cli kv get -field=username secret/demo/db)"
new_password="$(openssl rand -hex 16)"

vault_cli kv patch secret/demo/db password="$new_password" >/dev/null

synced=""
for _ in $(seq 1 30); do
  synced="$(kubectl -n demo get secret demo-db -o go-template='{{index .data "password" | base64decode}}' 2>/dev/null || true)"
  [ "$synced" = "$new_password" ] && break
  sleep 2
done
[ "$synced" = "$new_password" ] || fail "operator did not sync the new value within 60s"
pass "operator synced the rotated value"

[ "$(vault_cli kv get -field=username secret/demo/db)" = "$old_username" ] \
  || fail "rotation changed an unrelated field"
pass "unrelated fields kept their value"

kubectl -n demo rollout restart deployment/demo-app >/dev/null
kubectl -n demo rollout status deployment/demo-app --timeout=180s >/dev/null

mounted="$(kubectl -n demo exec deploy/demo-app -- cat /etc/demo-secrets/password)"
[ "$mounted" = "$new_password" ] || fail "workload did not pick up the rotated value"
pass "workload reads the rotated value after a rollout"

[ "$mounted" != "$old_password" ] || fail "value did not change"
pass "rotation test completed"

printf 'Rotation test passed. No value was written to disk or to this log.\n'
