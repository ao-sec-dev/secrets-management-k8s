#!/usr/bin/env bash
# Checks that the workload reads the current backend value through the
# operator, and that the value is not exposed as an environment variable.
set -euo pipefail

# shellcheck disable=SC1090,SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

cluster_ready

remote="$(vault_cli kv get -field=password secret/demo/db)"
synced="$(kubectl -n demo get secret demo-db -o go-template='{{index .data "password" | base64decode}}')"
ready="$(kubectl -n demo get externalsecret demo-db -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
mounted="$(kubectl -n demo exec deploy/demo-app -- cat /etc/demo-secrets/password)"

[ "$ready" = "True" ] || fail "ExternalSecret demo-db is not Ready (condition: ${ready:-missing})"
pass "ExternalSecret demo-db is Ready"

[ "$synced" = "$remote" ] || fail "synced Secret differs from the Vault value"
pass "Secret demo-db matches the Vault value"

[ "$mounted" = "$remote" ] || fail "mounted file differs from the Vault value"
pass "workload sees the value at /etc/demo-secrets/password"

if grep -qE 'secretKeyRef|envFrom' <<<"$(kubectl -n demo get deployment demo-app -o yaml)"; then
  fail "deployment exposes secrets through environment variables"
fi
pass "no secret value is exposed through environment variables"

printf 'All checks passed.\n'
