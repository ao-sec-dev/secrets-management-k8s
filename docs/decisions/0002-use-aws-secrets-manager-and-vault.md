# 0002. AWS Secrets Manager in production, Vault as the alternative

Status: accepted

## Context

The portfolio targets AWS and Kubernetes, and it also needs a backend that can run locally without a cloud account. The backend decides how much of the repository can be tested, and how the operator authenticates.

## Options considered

1. **AWS Systems Manager Parameter Store.** Cheap and simple. It is designed for configuration; secret values have fewer features (no native rotation for arbitrary secrets, lower value size).
2. **AWS Secrets Manager.** Purpose-built for secrets: versioning with `AWSCURRENT`/`AWSPREVIOUS`, KMS encryption, rotation through a Lambda function, CloudTrail data events, and resource policies.
3. **HashiCorp Vault.** Provider-neutral, works on-premises, rich audit. It needs its own HA, unsealing and upgrade process, and it adds a second platform to operate.
4. **Encrypted values in Git.** No external service, but rotation is a commit and access is hard to audit. Rejected in ADR 0001.

## Decision

Use option 2 as the production backend and option 3 as the supported alternative:

- AWS Secrets Manager, secret `platform/demo/db` (JSON), KMS-encrypted, read with IRSA. No access key is created for the operator.
- Vault with KV v2 and the Kubernetes auth method, for on-premises clusters and for the local lab. The lab uses a dev server and a root token that only exists in a throwaway cluster; it is labelled test-only in the manifests.
- Both backends sit behind the same `ExternalSecret` shape, so an application does not depend on the provider.

## Consequences

- Secrets Manager costs per secret and per API call. A 1-minute refresh across many secrets adds API calls; the interval is a cost and freshness trade-off.
- The IAM policy is the real access boundary: it is scoped to `platform/*` and allows only `DescribeSecret` and `GetSecretValue`. If a customer-managed KMS key is used, `kms:Decrypt` must be added for that key.
- Automatic rotation uses an AWS rotation function or an external job. The runbook and the test record define the manual path that the automation must match.
- The Vault path needs HA, storage, unsealing and audit devices before production. The repo documents the pattern and tests the flow; it does not deploy production Vault.
- A backend change would replace the store objects, not the applications.
