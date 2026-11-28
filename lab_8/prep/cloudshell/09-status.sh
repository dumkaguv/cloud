#!/usr/bin/env bash
# Evidence for the report: service, deployments, tasks per AZ, target health, events, images.
set -euo pipefail; source "$(dirname "$0")/00-env.sh" >/dev/null

say "service $SERVICE"
aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" \
    --query 'services[0].{status:status,desired:desiredCount,running:runningCount,pending:pendingCount,taskDef:taskDefinition,circuitBreaker:deploymentConfiguration.deploymentCircuitBreaker}' \
    --output json | mask
aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" \
    --query 'services[0].deployments[].{status:status,rollout:rolloutState,taskDef:taskDefinition,running:runningCount,failed:failedTasks}' \
    --output table | sed 's#arn:aws:ecs:[^|]*task-definition/##g' | mask

say "tasks"
TASKS="$(aws ecs list-tasks --cluster "$CLUSTER" --service-name "$SERVICE" --query 'taskArns' --output text)"
if [ -n "$TASKS" ]; then
    aws ecs describe-tasks --cluster "$CLUSTER" --tasks $TASKS \
        --query 'tasks[].{task:taskArn,az:availabilityZone,status:lastStatus,taskDef:taskDefinitionArn,ip:attachments[0].details[?name==`privateIPv4Address`]|[0].value,started:startedAt}' \
        --output table | sed -e 's#arn:aws:ecs:[^|]*task/[^/]*/##g' -e 's#arn:aws:ecs:[^|]*task-definition/##g' | mask
fi

say "targets in $TG_NAME"
TG_ARN="$(aws elbv2 describe-target-groups --names "$TG_NAME" --query 'TargetGroups[0].TargetGroupArn' --output text)"
aws elbv2 describe-target-health --target-group-arn "$TG_ARN" \
    --query 'TargetHealthDescriptions[].{ip:Target.Id,az:Target.AvailabilityZone,state:TargetHealth.State,reason:TargetHealth.Reason}' --output table

say "last service events"
aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" \
    --query 'services[0].events[:10].[createdAt,message]' --output text | mask

say "images in $ECR_REPO"
aws ecr describe-images --repository-name "$ECR_REPO" \
    --query 'sort_by(imageDetails,&imagePushedAt)[].{tag:imageTags[0],pushed:imagePushedAt,bytes:imageSizeInBytes,scan:imageScanStatus.status}' --output table
