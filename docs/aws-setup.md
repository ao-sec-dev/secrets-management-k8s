# AWS setup: Secrets Manager and IRSA

This is the production pattern. The local lab does not need an AWS account.

## Prerequisites

- An EKS cluster with an IAM OIDC provider (`eksctl utils associate-iam-oidc-provider` if it is missing).
- `aws`, `helm` and `kubectl` with access to the cluster.
- Permission to create IAM policies and roles.

The values below are examples. Replace the account ID, region and OIDC ID with your own.

```bash
export ACCOUNT_ID=123456789012
export REGION=eu-west-1
export CLUSTER=example-cluster
export OIDC_ID=EXAMPLEOIDC
```

## 1. Create the read-only policy

`deploy/aws/iam-policy.json` allows only `DescribeSecret` and `GetSecretValue` on `platform/*`. Adjust the prefix if your naming differs.

```bash
aws iam create-policy \
  --policy-name eso-secrets-reader \
  --policy-document file://deploy/aws/iam-policy.json
```

If the secrets use a customer-managed KMS key, add a statement for `kms:Decrypt` on that key. Without it, the operator reads the metadata but fails to decrypt the value.

## 2. Create the role

`deploy/aws/trust-policy.json` restricts the role to the operator service account.

```bash
aws iam create-role \
  --role-name eso-secrets-reader \
  --assume-role-policy-document file://deploy/aws/trust-policy.json

aws iam attach-role-policy \
  --role-name eso-secrets-reader \
  --policy-arn "arn:aws:iam::${ACCOUNT_ID}:policy/eso-secrets-reader"
```

The condition key must match the OIDC provider of the cluster:

```text
oidc.eks.<region>.amazonaws.com/id/<OIDC_ID>:sub = system:serviceaccount:external-secrets:external-secrets
```

With `eksctl`, `eksctl create iamserviceaccount --name external-secrets --namespace external-secrets --cluster "$CLUSTER" --attach-policy-arn <policy-arn> --override-existing-serviceaccounts --approve` creates the role and annotates the service account. Then the annotation in `values-aws.yaml` is not needed.

## 3. Install the operator with IRSA

```bash
helm repo add external-secrets https://charts.external-secrets.io
helm repo update

helm upgrade --install external-secrets external-secrets/external-secrets \
  --namespace external-secrets --create-namespace \
  --version 2.15.0 \
  --values deploy/eso/values.yaml \
  --values deploy/eso/values-aws.yaml \
  --wait
```

## 4. Create the store

Set the region in `deploy/aws/clustersecretstore.yaml` before applying it.

```bash
kubectl apply -f deploy/aws/clustersecretstore.yaml
kubectl get clustersecretstore aws-secrets-manager
```

`STATUS` must be `Valid`. If it is not, the event shows whether IAM or the service account is wrong.

## 5. Create the secret and sync it

Use example values. Replace the password before storing it; do not commit the output.

```bash
aws secretsmanager create-secret \
  --name platform/demo/db \
  --secret-string '{"username":"app","password":"replace-at-creation","host":"db.demo.svc"}'

kubectl create namespace demo
kubectl apply -f deploy/aws/clustersecretstore.yaml
kubectl apply -f examples/externalsecrets/aws-db.yaml
kubectl apply -f examples/app/

kubectl -n demo wait --for=condition=Ready externalsecret/demo-db --timeout=180s
```

The `ExternalSecret` refreshes every minute. The workload reads `/etc/demo-secrets`.

## 6. Check

```bash
kubectl -n demo get externalsecret demo-db
kubectl -n demo get secret demo-db
kubectl -n demo exec deploy/demo-app -- ls -l /etc/demo-secrets
```

## Cost and scope

- Secrets Manager charges per secret per month and per 10,000 API calls. A 1-minute refresh per ExternalSecret is a real cost at scale; increase `refreshInterval` when freshness allows it.
- The example creates one secret and one policy. It does not create the EKS cluster or the OIDC provider.
- CloudTrail data events for Secrets Manager are an extra cost; they are the audit trail for `SEC-03` and `SM-07`.
