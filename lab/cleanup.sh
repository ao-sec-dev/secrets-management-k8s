#!/usr/bin/env bash
# Deletes the local lab cluster and its temporary kubeconfig.
set -euo pipefail

# shellcheck disable=SC1090,SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if cluster_exists; then
  kind delete cluster --name "$CLUSTER"
fi

rm -rf "$LAB_STATE"
printf 'Lab cluster %s removed.\n' "$CLUSTER"
