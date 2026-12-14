# Architecture of secrets-management-k8s

The repository keeps secret values out of Git, CI variables and image layers. A secret lives in an external manager. The External Secrets Operator (ESO) reads it and writes a native Kubernetes Secret, which the workload mounts as a file.

## Diagrams

The README shows the project flow. This page shows the reference architecture with the trust boundaries.

![Reference architecture of secrets-management-k8s](images/architecture.svg)

English alt text: Reference architecture of secrets-management-k8s. AWS Secrets Manager or HashiCorp Vault holds the secret. The External Secrets Operator runs in its own namespace, authenticates with AWS IRSA or the Vault Kubernetes auth method, reads the value and writes a Kubernetes Secret named demo-db in the demo namespace. The workload demo-app mounts that Secret as a read-only file at /etc/demo-secrets and does not use environment variables. Three trust boundaries are marked: B1 external provider, B2 operator, B3 namespace demo.

Texto alternativo (español): Arquitectura de referencia de secrets-management-k8s. AWS Secrets Manager o HashiCorp Vault guarda el secreto. El External Secrets Operator corre en su propio namespace, se autentica con IRSA de AWS o con el método Kubernetes de Vault, lee el valor y escribe un Secret de Kubernetes llamado demo-db en el namespace demo. La carga demo-app monta ese Secret como archivo de solo lectura en /etc/demo-secrets y no usa variables de entorno. Se marcan tres límites de confianza: B1 proveedor externo, B2 operador, B3 namespace demo.

## Components

| Component | Role |
|---|---|
| AWS Secrets Manager | Source of truth in production. Stores the JSON value, keeps versions and uses a KMS key. CloudTrail records access. Secret name in this repo: `platform/demo/db` |
| IAM role `eso-secrets-reader` | Assumed by the operator through IRSA. The trust policy limits it to the service account `external-secrets/external-secrets`. The permission policy reads only `platform/*` |
| HashiCorp Vault | Alternative backend, and the backend used by the local lab. The production example uses the Kubernetes auth method, so no static token is stored in the cluster |
| External Secrets Operator 2.15.0 | Controller, webhook and cert controller. Watches `ExternalSecret`, `SecretStore` and `ClusterSecretStore` objects and writes Secrets through the Kubernetes API |
| `ClusterSecretStore/aws-secrets-manager` | Cluster-wide provider configuration for AWS. It contains no credential: the operator signs a JWT with its service account and exchanges it for temporary AWS credentials |
| `SecretStore/vault` | Namespace-scoped provider configuration for Vault |
| `ExternalSecret/demo-db` | Declares which remote value to copy, the refresh interval and the target Secret. It owns the target |
| `Secret/demo-db` | Materialized copy in the `demo` namespace. It lives in etcd, so encryption at rest and RBAC apply |
| `Deployment/demo-app` | Consumer. Mounts the Secret as read-only files with mode 0440, runs as non-root with `fsGroup` 65534, drops all capabilities and has a default-deny NetworkPolicy |

## Data flow

1. A platform engineer, or an automated rotation job, writes a new version of the value to Secrets Manager or Vault.
2. The operator authenticates to the backend. With AWS it uses IRSA: the projected service account token is exchanged for temporary credentials through STS. With Vault it uses the Kubernetes auth method.
3. The controller reads the remote value and compares it with the current object.
4. On a change, the operator creates or updates `Secret/demo-db` in the `demo` namespace. The Secret carries an owner reference to the `ExternalSecret`.
5. The kubelet projects the Secret into the pod as files under `/etc/demo-secrets`, readable only by the non-root user.
6. The application reads the files at startup. A rotation is completed by a rollout restart, unless the application reloads the files itself.
7. `refreshInterval` (15 seconds in the lab, 1 minute in the AWS example) decides how quickly a new version reaches the cluster.

## Trust boundaries

| Boundary | What crosses it | Main risks | Controls |
|---|---|---|---|
| B1 provider to operator | Secret value over TLS; temporary AWS credentials or a Vault token | Stolen role token, over-broad IAM policy, TLS interception | IRSA with a service-account condition, least-privilege policy scoped to `platform/*`, TLS, CloudTrail data events, short-lived credentials |
| B2 operator | Helm chart, container images, CRDs, webhook | Compromised chart or image, excessive RBAC, webhook outage | Chart version pinned, restricted security context (non-root, read-only root filesystem, all capabilities dropped, resource limits), operator in its own namespace, RBAC reviewed with the chart |
| B3 namespace `demo` | Secret object, mounted files | Any pod that can read Secrets or the node filesystem reads the value; etcd compromise | Namespace RBAC, no `hostPath`, files mounted read-only with mode 0440 and a dedicated `fsGroup`, Pod Security Admission `restricted`, default-deny NetworkPolicy, etcd encryption at rest |
| Human and CI access | Console and CLI access to the provider | Long-lived keys, unlogged reads | SSO with MFA, no access keys in the repository or in CI, CloudTrail and Vault audit devices |

## Failure modes

| Event | Effect | Response |
|---|---|---|
| Operator pod down | Existing Secrets stay; no refresh | Alert on the controller deployment; the workload keeps the last value |
| Backend unreachable or IAM denied | `ExternalSecret` reports `Ready=False` with the provider error | Alert on the `Ready` condition; fix credentials or connectivity; the last value remains |
| Value rotated in the backend | Secret updates after `refreshInterval`; the running process keeps the old value until it reloads | Follow the rotation runbook: rollout restart and verification |
| Remote secret deleted | ESO reports the error; with `deletionPolicy: Retain` the Kubernetes Secret is kept | Remove the Secret deliberately after the application stops using it |
| Secret leaked | Value can be read by anyone with the Secret or the backend value | Rotate immediately, roll out, review audit logs, reduce scope |

## What this repository does not cover

- etcd encryption at rest, audit logging and network policy enforcement belong to the cluster platform. This repo documents them as dependencies and tests the workload side.
- Cloud IAM provisioning is documented in [aws-setup.md](aws-setup.md) and belongs to `terraform-secure-eks` in a real environment.
- Application code that reloads secrets without a restart is out of scope; the demo uses a restart.
