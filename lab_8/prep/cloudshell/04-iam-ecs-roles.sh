#!/usr/bin/env bash
# Task 2: two roles for ECS.
#   timecapsule-dev-ecs-execution-role - used by the ECS agent: pull from ECR, write logs,
#                                        read the DB password parameter.
#   timecapsule-dev-ecs-task-role      - used by the PHP code: S3, DynamoDB, SNS.
# Both can be assumed only by ecs-tasks.amazonaws.com on behalf of THIS account.
set -euo pipefail; source "$(dirname "$0")/00-env.sh"
TRUST="$(render "$PREP_DIR/iam/ecs-tasks-trust.json")"

ensure_role() {  # name description
    if aws iam get-role --role-name "$1" >/dev/null 2>&1; then
        aws iam update-assume-role-policy --role-name "$1" --policy-document "file://$TRUST"
        echo "role $1 exists (trust policy refreshed)"
    else
        aws iam create-role --role-name "$1" --description "$2" \
            --assume-role-policy-document "file://$TRUST" --tags $(tags_kv "$1") >/dev/null
        echo "role $1 created"
    fi
}

say "execution role"
ensure_role "$EXEC_ROLE" "TimeCapsule ECS agent: ECR pull, CloudWatch Logs, DB password parameter"
aws iam attach-role-policy --role-name "$EXEC_ROLE" \
    --policy-arn arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy
aws iam put-role-policy --role-name "$EXEC_ROLE" --policy-name "$P-ecs-execution-secrets" \
    --policy-document "file://$(render "$PREP_DIR/iam/execution-role-secrets-policy.json")"

say "task role"
ensure_role "$TASK_ROLE" "TimeCapsule app code in ECS: S3 uploads, DynamoDB sessions, SNS events"
# Reuse the customer managed policies of LR4/LR6/LR7 (same permissions as the EC2 role).
missing=0
for name in "$P-app-s3" "$P-app-sessions" "$P-app-events"; do
    arn="$(aws iam list-policies --scope Local --query "Policies[?PolicyName=='$name'].Arn | [0]" --output text)"
    if [ "$arn" != "None" ]; then
        aws iam attach-role-policy --role-name "$TASK_ROLE" --policy-arn "$arn"
        echo "attached $name"
    else
        echo "managed policy $name not found (inline on the EC2 role?)"; missing=1
    fi
done
if [ "$missing" = 1 ]; then
    echo "-> adding inline policy $P-ecs-task-access with S3 + DynamoDB + SNS instead"
    aws iam put-role-policy --role-name "$TASK_ROLE" --policy-name "$P-ecs-task-access" \
        --policy-document "file://$(render "$PREP_DIR/iam/task-role-policy.json")"
fi

say "result"
for r in "$EXEC_ROLE" "$TASK_ROLE"; do
    echo "# $r"
    echo "  managed: $(aws iam list-attached-role-policies --role-name "$r" --query 'AttachedPolicies[].PolicyName' --output text)"
    echo "  inline : $(aws iam list-role-policies --role-name "$r" --query 'PolicyNames' --output text)"
done | mask
