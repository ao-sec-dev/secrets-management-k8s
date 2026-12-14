# Rotation test record

Result: **passed**. A password was rotated in Vault, the operator synced it into the cluster, a restart made the workload read the new value, and an unrelated field kept its value. No secret value appears in this record.

## Environment

| Item | Value |
|---|---|
| Date | 2026-12-13, 23:37 to 23:47 local time (2026-12-14T02:37Z to 02:47Z) |
| Host | macOS 15, arm64 |
| Container runtime | Docker 27.5.1 through a Docker-compatible context (Kiri) |
| Cluster | kind v0.33.0, Kubernetes v1.37.0 (`kindest/node:v1.37.0`), single control plane |
| External Secrets Operator | chart `external-secrets-2.15.0`, app `v2.15.0`, CRDs `external-secrets.io/v1` |
| Backend | HashiCorp Vault `hashicorp/vault:2.2.2`, dev mode, in-memory storage, no TLS |
| Workload | `busybox:1.37.0`, non-root, read-only root filesystem, default-deny NetworkPolicy |
| Commands | `lab/setup.sh`, `lab/verify.sh`, `lab/rotate.sh` from the repository root |

The Vault dev server and its root token exist only inside this throwaway cluster. Production uses the Kubernetes auth method in `deploy/vault/secretstore.yaml`; the lab store is marked test-only.

## Setup

`lab/setup.sh` completed with exit code 0. It created the kind cluster, installed External Secrets Operator 2.15.0, deployed the test Vault, generated a random password with `openssl rand -hex 16`, wrote it to `secret/demo/db`, and created the store, the `ExternalSecret` and the demo workload.

Observed state after setup:

```text
externalsecret/demo-db   SecretStore   vault   15s   SecretSynced   True
deployment "demo-app" successfully rolled out
```

The `ExternalSecret` reached `Ready=True` with reason `SecretSynced`, and the target Secret carries an owner reference to `ExternalSecret/demo-db`.

## Verification (SEC-02 and SM-03)

`lab/verify.sh` exited 0:

```text
PASS: ExternalSecret demo-db is Ready
PASS: Secret demo-db matches the Vault value
PASS: workload sees the value at /etc/demo-secrets/password
PASS: no secret value is exposed through environment variables
All checks passed.
```

The script compares three values without printing them: the password read from Vault, the decoded `password` key of `Secret/demo-db`, and the file mounted in the running pod. It also fails if the Deployment uses `secretKeyRef` or `envFrom`.

The projected files are readable by the container user and its group only:

```text
-r--r-----    1 root     nobody          32 Dec 14 02:44 password
```

## Rotation (SEC-03)

`lab/rotate.sh` exited 0:

```text
PASS: operator synced the rotated value
PASS: unrelated fields kept their value
PASS: workload reads the rotated value after a rollout
PASS: rotation test completed
Rotation test passed. No value was written to disk or to this log.
```

Sequence exercised:

1. Read the current password and the `username` field from Vault.
2. Generate a new random password and run `vault kv patch secret/demo/db password=...`, which changes one field and keeps the others.
3. Poll `Secret/demo-db` until it holds the new value. It did so within the 60-second window, consistent with `refreshInterval: 15s`.
4. Check that `username` still has its previous value.
5. Run `kubectl rollout restart` and wait for the rollout.
6. Read the mounted file in the new pod and check that it holds the new value and not the old one.

The `ExternalSecret` status after the test:

```text
Ready=True, reason=SecretSynced, message=secret synced
```

## Supporting checks

| Check | Command | Result |
|---|---|---|
| Operator security context | `kubectl -n external-secrets get deploy external-secrets -o jsonpath='{...securityContext}'` | `runAsNonRoot: true`, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault` |
| Workload files | `kubectl -n demo exec deploy/demo-app -- ls -lL /etc/demo-secrets` | mode 0440, group `nobody` (65534) |
| Manifest schemas | `kubeconform -strict` with the CRDs catalog | 13 resources, 13 valid, 0 errors |
| Workload lint | `kube-linter` with the checks used in CI | no lint errors |

## Defects found and fixed during the test

All were found by running the lab, not by reading it. The scripts were re-run from scratch after each fix, and the final run passed end to end.

1. **The Vault pod did not start.** `runAsNonRoot: true` without `runAsUser` made the kubelet reject the image, whose default user is root; the pod stayed in `CreateContainerConfigError`. Fixed by setting `runAsUser: 100` in `lab/vault/deployment.yaml`.
2. **The workload could not read the mounted file.** The kubelet writes Secret files owned by `root`, so a non-root container could not open the file even though it was mounted. The first run failed with `Permission denied`. Fixed with `fsGroup: 65534` on the pod and `defaultMode: 0440` on the volume, then re-verified. The decision is recorded in ADR 0003.
3. **Setup raced the operator's refresh.** On a repeat run the new Vault value existed but the `ExternalSecret` was still `Ready` from the previous run, so `verify.sh` compared against a stale Secret. The script was right to fail. `setup.sh` now polls the target Secret until it holds the value just written, instead of trusting the `Ready` condition alone.
4. **The running pod kept the previous value.** With the Secret updated and the pod untouched, `verify.sh` found the mounted file still holding the old password. This is the behaviour ADR 0003 describes: the process reads the files at startup. `setup.sh` now performs the same rollout restart that the rotation runbook requires. The failure is also evidence that the restart step is not optional.

## Not covered by this run

- The AWS Secrets Manager path (`deploy/aws/`, `examples/externalsecrets/aws-db.yaml`) was validated by schema and review only. Running it needs an EKS cluster, an OIDC provider and IAM permissions; those would add cost and credentials to CI.
- Vault HA, storage, unsealing and audit devices are production concerns and are out of scope for the lab. The lab uses dev mode.
- Applications that reload secrets on file change would not need the restart step. The demo does not assume it.
