#!/usr/bin/env bash
# Creates a local kind cluster, installs External Secrets Operator and a
# test-only Vault server, then syncs one secret into the demo namespace.
set -euo pipefail

# shellcheck disable=SC1090,SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

ESO_VERSION="${ESO_VERSION:-2.15.0}"

need_tools docker kind kubectl helm openssl
docker_ok

if ! cluster_exists; then
  kind create cluster --name "$CLUSTER" --kubeconfig "$KUBECONFIG" --wait 180s
elif [ ! -s "$KUBECONFIG" ]; then
  kind export kubeconfig --name "$CLUSTER" --kubeconfig "$KUBECONFIG"
fi
kubectl cluster-info >/dev/null

helm repo add external-secrets https://charts.external-secrets.io >/dev/null 2>&1 || true
helm repo update external-secrets >/dev/null

helm upgrade --install external-secrets external-secrets/external-secrets \
  --namespace external-secrets \
  --create-namespace \
  --version "$ESO_VERSION" \
  --values "${LAB_ROOT}/deploy/eso/values.yaml" \
  --wait \
  --timeout 5m

kubectl apply -f "${LAB_ROOT}/lab/vault/"
kubectl -n vault rollout status deployment/vault --timeout=180s

kubectl create namespace demo --dry-run=client -o yaml | kubectl apply -f -

# The value is generated for each run and never committed.
password="$(openssl rand -hex 16)"
vault_cli kv put secret/demo/db \
  username=app \
  password="$password" \
  host=db.demo.svc >/dev/null

# Lab only: the dev root token in a throwaway cluster. Production uses the
# Kubernetes auth method (deploy/vault/secretstore.yaml).
kubectl -n demo create secret generic vault-token \
  --from-literal=token=root \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -f "${LAB_ROOT}/lab/vault/secretstore.yaml"
kubectl apply -f "${LAB_ROOT}/examples/externalsecrets/vault-db.yaml"
kubectl -n demo wait --for=condition=Ready externalsecret/demo-db --timeout=180s

# The ExternalSecret may already be Ready from a previous run, so wait for the
# new value itself instead of trusting the condition alone.
synced=""
for _ in $(seq 1 60); do
  synced="$(kubectl -n demo get secret demo-db -o go-template='{{index .data "password" | base64decode}}' 2>/dev/null || true)"
  [ "$synced" = "$password" ] && break
  sleep 2
done
[ "$synced" = "$password" ] || fail "operator did not sync the new value within 120s"

kubectl apply -f "${LAB_ROOT}/examples/app/"
kubectl -n demo rollout status deployment/demo-app --timeout=180s

# The process reads the files at startup, so restart it after a sync. This is
# the same step the rotation runbook requires.
kubectl -n demo rollout restart deployment/demo-app >/dev/null
kubectl -n demo rollout status deployment/demo-app --timeout=180s

printf 'Lab ready. KUBECONFIG=%s\n' "$KUBECONFIG"
printf 'Next: %s and %s\n' "${LAB_ROOT}/lab/verify.sh" "${LAB_ROOT}/lab/rotate.sh"
