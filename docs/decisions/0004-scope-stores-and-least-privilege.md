# 0004. One read-only cluster store for AWS, namespaced stores for Vault

Status: accepted

## Context

The operator can read a store from any namespace, or be limited to one. The choice decides who can create an `ExternalSecret` against which backend, and how much damage a compromised team namespace can do.

## Options considered

1. **One `ClusterSecretStore` per provider, used by every namespace.** Simple to operate; every team can request any secret the operator's identity can read.
2. **Namespaced `SecretStore` in every team namespace, each with its own credential.** Strong isolation, but it multiplies credentials and rotations.
3. **Direct cloud SDK access in each application.** No operator, but every workload needs a credential and there is no central audit or rotation.

## Decision

Use a mixed model:

- AWS: one platform-owned `ClusterSecretStore` with IRSA and a read-only policy scoped to `platform/*`. Teams cannot read outside that prefix even if they create an `ExternalSecret`.
- Vault: a namespaced `SecretStore` in the consumer namespace, with the Kubernetes auth method and a role bound to that namespace and service account.
- The operator lives in `external-secrets`; consumers only see their own Secret objects. The demo namespace has a default-deny NetworkPolicy and runs under Pod Security Admission `restricted`.

## Consequences

- The IAM policy and the Vault role are the real access boundaries. The store object is not a security boundary on its own.
- Any namespace that can create an `ExternalSecret` can read any value under `platform/*`. When teams must be limited further, add `conditions` with a namespace selector or use separate stores and cross-account roles.
- Adding a backend or a team means a new store and, for Vault, a new role. This is deliberate: the credential scope is explicit.
- Operator RBAC is cluster-wide. Chart upgrades must be reviewed, because new permissions would apply to every namespace.
