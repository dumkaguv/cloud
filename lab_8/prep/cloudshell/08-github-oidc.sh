#!/usr/bin/env bash
# Task 3: GitHub OIDC provider + deploy role that ONLY the main branch of
# dumkaguv-cloud/timecapsule can assume. Prints the role ARN for the repository secret
# AWS_DEPLOY_ROLE_ARN (copy it from the terminal; never screenshot that line).
set -euo pipefail; source "$(dirname "$0")/00-env.sh"
PROVIDER_ARN="arn:aws:iam::$ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"

say "OIDC provider token.actions.githubusercontent.com"
if aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$PROVIDER_ARN" >/dev/null 2>&1; then
    echo "exists"
else
    # IAM does not rely on the thumbprint for GitHub any more; the value is GitHub's documented one.
    aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com \
        --client-id-list sts.amazonaws.com \
        --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1 \
        --tags $(tags_kv github-actions-oidc) >/dev/null
    echo "created"
fi

say "role $GH_ROLE"
TRUST="$(render "$PREP_DIR/iam/github-oidc-trust.json")"
if aws iam get-role --role-name "$GH_ROLE" >/dev/null 2>&1; then
    aws iam update-assume-role-policy --role-name "$GH_ROLE" --policy-document "file://$TRUST"
    echo "exists (trust refreshed)"
else
    aws iam create-role --role-name "$GH_ROLE" --max-session-duration 3600 \
        --description "GitHub Actions of $GH_REPO (main only): push to ECR, deploy to ECS" \
        --assume-role-policy-document "file://$TRUST" --tags $(tags_kv "$GH_ROLE") >/dev/null
    echo "created"
fi
aws iam put-role-policy --role-name "$GH_ROLE" --policy-name "$P-github-deploy" \
    --policy-document "file://$(render "$PREP_DIR/iam/github-deploy-policy.json")"

say "trust condition (masked)"
aws iam get-role --role-name "$GH_ROLE" --query 'Role.AssumeRolePolicyDocument.Statement[0].Condition' --output json | mask
echo
echo "GitHub -> Settings -> Secrets and variables -> Actions:"
echo "  secret   AWS_DEPLOY_ROLE_ARN = $(aws iam get-role --role-name "$GH_ROLE" --query Role.Arn --output text)"
echo "  variable ECS_DEPLOY_ENABLED  = true   (only after the ECS service exists)"
echo "(the ARN line above is the only unmasked output - do not screenshot it)"
