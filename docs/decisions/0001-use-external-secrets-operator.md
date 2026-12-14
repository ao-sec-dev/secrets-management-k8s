# 0001. Use External Secrets Operator to sync secrets into Kubernetes

Status: accepted

## Context

A platform needs one way to deliver database passwords, API tokens and certificates to workloads. Each mechanism decides where the value is stored, how it reaches the pod, and how a rotation is applied.

## Options considered

1. **GitOps-encrypted secrets in the repository (Sealed Secrets, SOPS).** The value is encrypted in Git. Rotation means re-encrypting and committing, and any reader of the repository can decrypt with the right key. Audit of who read which value is weak.
2. **Secrets Store CSI driver.** Mounts values directly from the provider into the pod. No Kubernetes Secret object exists, which reduces the etcd exposure. The driver needs a node plugin, and some application patterns (environment variables, many Helm charts) expect a Secret object.
3. **External Secrets Operator.** Reads the provider and writes a native Secret. Applications and charts work unchanged. Rotation is controlled by `refreshInterval` and a restart. It adds an operator with cluster-wide RBAC.

## Decision

Use option 3:

- ESO 2.15.0, installed from its Helm chart with CRDs.
- Each application owns one `ExternalSecret` that points to a `SecretStore` or `ClusterSecretStore`.
- The synced Secret is owned by the `ExternalSecret` and kept when the object is deleted (`deletionPolicy: Retain`).

The CSI driver remains a valid option when a Secret object must never exist; it is recorded as an alternative, not implemented here.

## Consequences

- Secrets exist in etcd. Encryption at rest, tight RBAC and audit are mandatory and are listed in the architecture.
- The operator is a privileged component. It runs in its own namespace with a restricted security context, and its RBAC is reviewed with each chart upgrade.
- Applications must reload the value or be restarted after a rotation. The runbook and the lab cover the restart.
- Chart upgrades can add CRDs and RBAC. The version is pinned in `deploy/eso/values.yaml`.
