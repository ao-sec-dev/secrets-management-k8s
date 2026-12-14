# Rotation runbook

This runbook rotates one secret value from the external manager to the running workload. It applies to AWS Secrets Manager and to Vault. The lab test that exercises it is recorded in [rotation-test-record.md](rotation-test-record.md).

## Scope and owners

- One secret, one environment per change.
- Owner: the team that owns the application.
- Approver: the platform team, when the secret protects shared infrastructure.
- Target frequency: every 90 days, or immediately after a suspected exposure.

## Preconditions

1. The `ExternalSecret` is `Ready=True`.
2. The workload starts from a clean state, so a rollout is safe.
3. The previous value is known. Secrets Manager keeps it as `AWSPREVIOUS`; Vault keeps the previous version of the key.
4. Alerts on the `Ready` condition reach the owner, so a failed sync is visible.

## Procedure

### 1. Open the change

Record the secret name, environment, owner, reason and the planned rollback time.

### 2. Write the new value to the backend

AWS Secrets Manager:

```bash
aws secretsmanager put-secret-value \
  --secret-id platform/demo/db \
  --secret-string '{"username":"app","password":"<new-value>","host":"db.demo.svc"}'
```

Vault:

```bash
vault kv patch secret/demo/db password='<new-value>'
```

`put-secret-value` creates a new version and moves the previous one to `AWSPREVIOUS`. `kv patch` updates one field and keeps the others.

### 3. Wait for the operator to sync

```bash
kubectl -n demo wait --for=condition=Ready externalsecret/demo-db --timeout=180s
```

The Secret updates within `refreshInterval` (1 minute in the AWS example). A `Ready=False` here is a stop signal: check the event before continuing.

### 4. Restart the consumers

```bash
kubectl -n demo rollout restart deployment/demo-app
kubectl -n demo rollout status deployment/demo-app --timeout=180s
```

The file mount is updated by the kubelet, but the process reads it at startup. Without the restart, the application keeps the old value.

### 5. Verify

- The application health check passes.
- The connection to the database works with the new value.
- The Secret in the cluster and the backend hold the same value, without printing it.
- The old value fails if it is retried.

```bash
kubectl -n demo exec deploy/demo-app -- sha256sum /etc/demo-secrets/password
```

Compare the hash with the backend value, not the value itself in a ticket or chat.

### 6. Close the change

Record the time of the backend write, the time the Secret synced and the time the rollout completed.

## Rollback

1. Restore the previous value.

   ```bash
   aws secretsmanager put-secret-value \
     --secret-id platform/demo/db \
     --secret-string '<previous-json>'
   ```

   With Vault, write the previous version of the field.

2. Wait for the sync, then restart the consumers again.
3. Verify and reopen the change with the failure reason.

## Automation

- AWS Secrets Manager can rotate through a Lambda function on a schedule; the same steps 3 to 5 must run after the rotation.
- A rollout trigger watches the Secret hash for the application, so step 4 is automatic.
- The operator never writes to the backend. A rotation job must not rely on the operator.

## Failure cases

| Symptom | Likely cause | Action |
|---|---|---|
| `ExternalSecret` stays `Ready=False` | IAM denied, wrong secret name, provider unreachable | Fix the cause; the last value stays in the cluster |
| Secret updates but the app uses the old value | No rollout after the change | Restart the consumers and verify |
| New value rejected by the database | Rotation order or permissions on the database user | Roll back the value and rotate in the right order |
| Value appears in logs | The application logs the file content | Remove the log line, rotate again, treat the value as exposed |
