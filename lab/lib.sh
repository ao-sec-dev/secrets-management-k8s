#!/usr/bin/env bash
# Shared settings and helpers for the local lab scripts.
# shellcheck shell=bash

set -euo pipefail

LAB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB_STATE="${LAB_ROOT}/.local-lab"
CLUSTER="${CLUSTER:-secrets-lab}"
export CLUSTER
# The lab keeps its own kubeconfig so it never touches the user's contexts.
# Override with LAB_KUBECONFIG if needed.
export KUBECONFIG="${LAB_KUBECONFIG:-${LAB_STATE}/kubeconfig}"

mkdir -p "$LAB_STATE"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  printf 'PASS: %s\n' "$*"
}

need_tools() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || fail "missing tool: $tool"
  done
}

docker_ok() {
  docker info >/dev/null 2>&1 \
    || fail "Docker is not reachable. Start Docker or select the lab context (for example: docker context use kiri)"
}

cluster_exists() {
  local clusters
  clusters="$(kind get clusters 2>/dev/null || true)"
  grep -qx "$CLUSTER" <<<"$clusters"
}

cluster_ready() {
  kubectl cluster-info >/dev/null 2>&1 \
    || fail "cluster ${CLUSTER} is not reachable. Run lab/setup.sh first"
}

vault_cli() {
  kubectl -n vault exec deploy/vault -- \
    env VAULT_ADDR=http://127.0.0.1:8200 VAULT_TOKEN=root vault "$@"
}
