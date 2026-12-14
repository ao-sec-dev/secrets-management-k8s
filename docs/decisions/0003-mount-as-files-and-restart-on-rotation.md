# 0003. Mount secrets as files, refresh on a short interval, restart to rotate

Status: accepted

## Context

A synced Secret reaches the pod in more than one way, and each way changes the exposure and the rotation behaviour. The operator can also cache or template the value.

## Options considered

1. **Environment variables.** Supported by every chart, but the value is visible in `/proc/<pid>/environ`, in crash dumps, in process listings and in some log formats. Changing it requires a pod restart.
2. **Read-only volume mount.** The value appears as a file, readable only by the process user and its group with mode 0440. It is updated in the pod when the Secret changes, but many applications read it only at startup.
3. **CSI driver ephemeral volume.** No Secret object and automatic updates. Adds a node plugin and breaks charts that expect a Secret.

## Decision

Use option 2:

- The demo Deployment mounts `demo-db` at `/etc/demo-secrets` with `defaultMode: 0440` and `readOnly: true`. The pod sets `fsGroup: 65534`, because the kubelet owns Secret files as `root` and the container runs as a non-root user; without the group, the process cannot read the file at all.
- No `env`, `envFrom` or `secretKeyRef` is allowed in the demo; `lab/verify.sh` fails the check if one appears.
- `refreshInterval` is 1 minute in the AWS example and 15 seconds in the lab.
- The rotation runbook ends with a rollout restart, so the process reads the new file.

## Consequences

- A rotation is not complete until the consumer restarts. The runbook includes the rollout, the health check and the rollback.
- Applications that reload files on change can skip the restart; the repository does not assume it.
- Mode 0440 and a non-root user reduce accidental reads. Any process in the pod can read the file, which is the limit of file permissions; the real boundary is who can run a pod in the namespace. The Secret still lives in etcd, so encryption at rest remains required.
- If an application must use environment variables, it should be changed rather than templated; if that is impossible, the exception is recorded in the review.
