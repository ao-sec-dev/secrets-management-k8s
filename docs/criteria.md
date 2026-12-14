# Criteria for secrets-management-k8s

Each criterion states how it is verified. Two criteria are inherited from [container-security-review-guide](https://github.com/ao-sec-dev/container-security-review-guide): `SEC-02` and `SEC-03`. The `SM-*` criteria are specific to this repository.

Status values:

- **Verified:** a command in this repository proves it, and the result is recorded.
- **Reviewed:** the artifact is in the repository and was checked by reading it; it needs an environment to prove.
- **Dependency:** the control lives outside this repository and is documented as required.

## Criteria

| ID | Requirement | Verification | Status |
|---|---|---|---|
| SEC-02 | Workloads read secrets from an external manager, not from manifests, images or environment files | Every consumer uses an `ExternalSecret`; [lab/verify.sh](../lab/verify.sh) compares the Vault value, the synced Secret and the mounted file. No value is committed | Verified |
| SEC-03 | Rotation is documented and tested | [rotation.md](rotation.md) is the runbook; [rotation-test-record.md](rotation-test-record.md) records a completed lab run; [lab/rotate.sh](../lab/rotate.sh) repeats it | Verified |
| SM-01 | The operator authenticates to AWS without a static key | `deploy/eso/values-aws.yaml` uses an IRSA role annotation; `deploy/aws/trust-policy.json` restricts the role to the operator service account; no AWS key is created anywhere | Reviewed |
| SM-02 | The AWS policy is least privilege | `deploy/aws/iam-policy.json` allows only `DescribeSecret` and `GetSecretValue`, scoped to the `platform/*` prefix. No wildcard action and no write permission | Reviewed |
| SM-03 | Secrets reach the workload as files, not environment variables | `examples/app/deployment.yaml` mounts a volume; [lab/verify.sh](../lab/verify.sh) fails if the Deployment uses `secretKeyRef` or `envFrom` | Verified |
| SM-04 | The operator runs with a restricted security context | The chart sets non-root, read-only root filesystem, no privilege escalation and all capabilities dropped; `deploy/eso/values.yaml` pins limits. Check with the command below | Reviewed |
| SM-05 | The target Secret is owned by its ExternalSecret and has an explicit deletion policy | `target.creationPolicy: Owner` and `target.deletionPolicy: Retain` in both ExternalSecret examples | Reviewed |
| SM-06 | The refresh interval is bounded | 1 minute in production, 15 seconds in the lab. A longer interval delays rotation; a shorter interval increases provider API calls | Reviewed |
| SM-07 | Provider access is audited | AWS Secrets Manager: CloudTrail data events. Vault: audit devices. Both are platform configuration and are listed as dependencies | Dependency |
| SM-08 | The operator is isolated from team workloads | Operator in its own namespace; Vault `SecretStore` namespaced; the shared AWS store is read-only by policy; demo namespace has default-deny NetworkPolicy and runs under Pod Security Admission `restricted` | Reviewed |

## How to check SM-04

```bash
kubectl -n external-secrets get deployment external-secrets \
  -o jsonpath='{.spec.template.spec.containers[0].securityContext}'
```

The result must show `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true` and `capabilities.drop: ["ALL"]`. The chart sets these defaults; the lab confirms them.

## How to check SEC-02 and SM-03

```bash
./lab/setup.sh
./lab/verify.sh
```

## How to check SEC-03

```bash
./lab/rotate.sh
```

The command prints `PASS` lines and never prints the secret value.

## Inherited from the review guide

| Guide criterion | Where it is implemented here |
|---|---|
| SEC-02 Workloads read secrets from an external manager | `examples/externalsecrets/`, `deploy/aws/`, `deploy/vault/`, `lab/` |
| SEC-03 Rotation documented and tested | `docs/rotation.md`, `docs/rotation-test-record.md`, `lab/rotate.sh` |
