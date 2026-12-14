# secrets-management-k8s

[![CI](https://github.com/ao-sec-dev/secrets-management-k8s/actions/workflows/ci.yml/badge.svg)](https://github.com/ao-sec-dev/secrets-management-k8s/actions/workflows/ci.yml)

External secret management for Kubernetes. Workloads read credentials from AWS Secrets Manager in production, or from HashiCorp Vault, through the External Secrets Operator. Secret values are not stored in Git, and the cluster holds no static cloud key. The repository ships the operator values, the least-privilege IAM policy, a runnable local lab, and a rotation runbook that was tested end to end.

## Problem

Kubernetes Secrets are base64, not encryption. A team that copies credentials into manifests, Helm values, CI variables or `.env` files ends up with:

- secret values in Git history and build logs;
- static cloud access keys that outlive the person who created them;
- no rotation path, because rotating means editing every deployment;
- no audit trail of who read which value.

This repository shows one design that removes those four problems, and the evidence that the design works.

## Architecture

![Project architecture of secrets-management-k8s](docs/images/project-architecture.svg)

English alt text: Four-stage project architecture. Stage 1 keeps the value in AWS Secrets Manager, read with IRSA and a read-only policy on the platform prefix, or in HashiCorp Vault with the Kubernetes auth method. Stage 2 is the External Secrets Operator 2.15.0 with one ExternalSecret per application and a bounded refresh interval. Stage 3 delivers a native Secret owned by the ExternalSecret into the demo namespace, where a hardened workload mounts it as a read-only file. Stage 4 is rotation: the runbook, the recorded lab test with four sync and four rotation checks, and the CI verification gates.

Texto alternativo (español): Arquitectura de proyecto en cuatro etapas. La etapa 1 guarda el valor en AWS Secrets Manager, leído con IRSA y una política de solo lectura sobre el prefijo platform, o en HashiCorp Vault con el método de autenticación de Kubernetes. La etapa 2 es el External Secrets Operator 2.15.0 con un ExternalSecret por aplicación y un intervalo de refresco acotado. La etapa 3 entrega un Secret nativo propiedad del ExternalSecret en el namespace demo, donde una carga endurecida lo monta como archivo de solo lectura. La etapa 4 es la rotación: el runbook, la prueba de laboratorio registrada con cuatro comprobaciones de sincronización y cuatro de rotación, y las compuertas de verificación de CI.

The value lives in the external manager. The operator authenticates with IRSA (AWS) or the Kubernetes auth method (Vault), reads the value and writes a native Kubernetes Secret. The workload mounts that Secret as a read-only file. No credential is stored in the repository or in the cluster configuration.

- Components, data flow and trust boundaries: [docs/architecture.md](docs/architecture.md)
- AWS steps: [docs/aws-setup.md](docs/aws-setup.md)
- Rotation runbook: [docs/rotation.md](docs/rotation.md)

## Key decisions

- [0001](docs/decisions/0001-use-external-secrets-operator.md): sync secrets with the External Secrets Operator instead of encrypted Git or the CSI driver.
- [0002](docs/decisions/0002-use-aws-secrets-manager-and-vault.md): AWS Secrets Manager in production with IRSA; Vault as the supported alternative and local backend.
- [0003](docs/decisions/0003-mount-as-files-and-restart-on-rotation.md): mount secrets as files, refresh on a short interval, restart consumers to complete a rotation.
- [0004](docs/decisions/0004-scope-stores-and-least-privilege.md): one read-only cluster store for AWS, namespaced stores for Vault.

## Security criteria

This repository implements `SEC-02` and `SEC-03` from [container-security-review-guide](https://github.com/ao-sec-dev/container-security-review-guide): workloads read secrets from an external manager, and rotation is documented and tested. It adds eight supporting controls (`SM-01` to `SM-08`), each with a verification method. See [docs/criteria.md](docs/criteria.md).

| Area | Control | Verified by |
|---|---|---|
| Authentication | No static AWS key; IRSA restricted to the operator service account | `deploy/eso/values-aws.yaml`, `deploy/aws/trust-policy.json` |
| Authorization | Read-only policy scoped to `platform/*` | `deploy/aws/iam-policy.json` |
| Delivery | Secrets mounted as files, never as environment variables | `examples/app/deployment.yaml`, `lab/verify.sh` |
| Rotation | Runbook, test record and repeatable lab script | `docs/rotation.md`, `docs/rotation-test-record.md`, `lab/rotate.sh` |
| Isolation | Operator namespace, namespaced Vault store, default-deny NetworkPolicy, Pod Security Admission | `deploy/`, `examples/app/` |

## How to run it

### Local lab (no cloud account)

Prerequisites: Docker (or a Docker-compatible runtime such as Kiri), `kind`, `kubectl`, `helm`, `openssl`.

```bash
lab/setup.sh     # kind cluster, External Secrets Operator 2.15.0, Vault 2.2.2, demo workload
lab/verify.sh    # compares the Vault value, the synced Secret and the mounted file
lab/rotate.sh    # rotates the value, waits for the sync, restarts the workload, verifies
lab/cleanup.sh   # removes the cluster
```

The lab uses its own kubeconfig in `.local-lab/`, so it never changes the contexts you use for other clusters. Set `LAB_KUBECONFIG` to override it, or `CLUSTER` to change the cluster name.

The Vault server runs in dev mode with a known root token and no TLS, and the token is created only inside the throwaway cluster. The manifests are labelled test-only; production uses the Kubernetes auth method in `deploy/vault/secretstore.yaml`.

### AWS (production pattern)

Follow [docs/aws-setup.md](docs/aws-setup.md). In short:

1. Create the IAM policy and role from `deploy/aws/`.
2. Install the operator with `deploy/eso/values.yaml` and `deploy/eso/values-aws.yaml`.
3. Apply `deploy/aws/clustersecretstore.yaml` and `examples/externalsecrets/aws-db.yaml`.
4. Apply `examples/app/` and check the `ExternalSecret` is `Ready`.

## Verification

- Local lab: `lab/setup.sh`, `lab/verify.sh` and `lab/rotate.sh` run on a `kind` cluster with External Secrets Operator 2.15.0 and Vault 2.2.2. Results are recorded in [docs/rotation-test-record.md](docs/rotation-test-record.md).
- Continuous integration: YAML and link validation, `kubeconform` against the Kubernetes and External Secrets CRD schemas, `kube-linter` on the demo workload, and `shellcheck` on the lab scripts. See [.github/workflows/ci.yml](.github/workflows/ci.yml).
- The AWS path is validated by schema and review. It is not run against a live account, to avoid cost and credentials in CI.

## Rotation

The runbook is [docs/rotation.md](docs/rotation.md). In one line: write a new version in the provider, wait for the `ExternalSecret` to sync, restart the consumers, verify the hash, and roll back to the previous version if the check fails.

## Repository layout

```text
deploy/
  eso/          operator Helm values (base and AWS/IRSA overlay)
  aws/          IAM policy, trust policy and ClusterSecretStore
  vault/        production SecretStore with Kubernetes auth
examples/
  app/          hardened demo workload that mounts the synced Secret
  externalsecrets/  one ExternalSecret per backend
lab/
  setup.sh      kind cluster, operator and test-only Vault
  verify.sh     backend, Secret and mounted-file comparison
  rotate.sh     rotation test with restart
  cleanup.sh    cluster removal
docs/
  architecture.md, criteria.md, aws-setup.md, rotation.md
  decisions/    one ADR per decision
  images/       project flow and reference architecture, alt text in English and Spanish
```

## Status

Working and tested in the local lab. The AWS pattern is complete and reviewed, and the IAM and KMS steps need a real account to be exercised. Cluster-level controls that this repository depends on (etcd encryption, audit logging, Pod Security Admission) are documented in [docs/architecture.md](docs/architecture.md).

## License

MIT. See [LICENSE](LICENSE).
