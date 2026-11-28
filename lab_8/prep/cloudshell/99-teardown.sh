#!/usr/bin/env bash
# AFTER THE DEFENSE ONLY. Deletes the Lab 8 resources (not RDS/S3/DynamoDB/SNS/Lambda -
# those go with Tag Editor, see the lab text). Asks before every group.
set -uo pipefail; source "$(dirname "$0")/00-env.sh"
ask() { read -rp "$1 [y/N] " a; [ "$a" = "y" ]; }

if ask "Delete ECS service + cluster + task definitions + log group?"; then
    aws ecs update-service --cluster "$CLUSTER" --service "$SERVICE" --desired-count 0 >/dev/null 2>&1
    aws ecs delete-service --cluster "$CLUSTER" --service "$SERVICE" --force >/dev/null 2>&1
    aws ecs wait services-inactive --cluster "$CLUSTER" --services "$SERVICE" 2>/dev/null
    for td in $(aws ecs list-task-definitions --family-prefix "$TASK_FAMILY" --query 'taskDefinitionArns' --output text); do
        aws ecs deregister-task-definition --task-definition "$td" >/dev/null
        aws ecs delete-task-definitions --task-definitions "$td" >/dev/null 2>&1
    done
    aws ecs delete-cluster --cluster "$CLUSTER" >/dev/null
    aws logs delete-log-group --log-group-name "$LOG_GROUP"
fi
if ask "Delete ALB + target group $TG_NAME?"; then
    bash "$(dirname "$0")/90-pause.sh" >/dev/null 2>&1
    TG_ARN="$(aws elbv2 describe-target-groups --names "$TG_NAME" --query 'TargetGroups[0].TargetGroupArn' --output text 2>/dev/null)"
    [ -n "$TG_ARN" ] && aws elbv2 delete-target-group --target-group-arn "$TG_ARN"
fi
if ask "Delete ECR repository $ECR_REPO WITH all images?"; then
    aws ecr delete-repository --repository-name "$ECR_REPO" --force >/dev/null
fi
if ask "Delete SG $ECS_SG_NAME (and its rule in the RDS SG)?"; then
    aws ec2 revoke-security-group-ingress --group-id "$RDS_SG" --ip-permissions \
        "[{\"IpProtocol\":\"tcp\",\"FromPort\":5432,\"ToPort\":5432,\"UserIdGroupPairs\":[{\"GroupId\":\"$ECS_SG\"}]}]" >/dev/null
    aws ec2 delete-security-group --group-id "$ECS_SG"
fi
if ask "Delete IAM roles $EXEC_ROLE, $TASK_ROLE, $GH_ROLE and the GitHub OIDC provider?"; then
    for r in "$EXEC_ROLE" "$TASK_ROLE" "$GH_ROLE"; do
        for a in $(aws iam list-attached-role-policies --role-name "$r" --query 'AttachedPolicies[].PolicyArn' --output text); do
            aws iam detach-role-policy --role-name "$r" --policy-arn "$a"; done
        for p in $(aws iam list-role-policies --role-name "$r" --query 'PolicyNames' --output text); do
            aws iam delete-role-policy --role-name "$r" --policy-name "$p"; done
        aws iam delete-role --role-name "$r"
    done
    aws iam delete-open-id-connect-provider --open-id-connect-provider-arn \
        "arn:aws:iam::$ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"
fi
if ask "Delete SSM parameter $PARAM_NAME?"; then
    aws ssm delete-parameter --name "$PARAM_NAME"
fi
echo "Then: Resource Groups -> Tag Editor, Project=timecapsule; Billing and Cost Management."
