#!/usr/bin/env bash
# Task 1: private ECR repository, immutable tags, scan on push, lifecycle policy.
set -euo pipefail; source "$(dirname "$0")/00-env.sh"

say "ECR repository $ECR_REPO"
if ! aws ecr describe-repositories --repository-names "$ECR_REPO" >/dev/null 2>&1; then
    aws ecr create-repository --repository-name "$ECR_REPO" \
        --image-tag-mutability IMMUTABLE \
        --image-scanning-configuration scanOnPush=true \
        --encryption-configuration encryptionType=AES256 \
        --tags $(tags_kv "$ECR_REPO") >/dev/null
    echo "created"
else
    echo "exists"
    aws ecr put-image-tag-mutability --repository-name "$ECR_REPO" --image-tag-mutability IMMUTABLE >/dev/null
fi
aws ecr put-lifecycle-policy --repository-name "$ECR_REPO" \
    --lifecycle-policy-text "file://$PREP_DIR/ecr/lifecycle-policy.json" >/dev/null

aws ecr describe-repositories --repository-names "$ECR_REPO" \
    --query 'repositories[0].{name:repositoryName,uri:repositoryUri,tags:imageTagMutability,scanOnPush:imageScanningConfiguration.scanOnPush}' \
    --output table | mask
