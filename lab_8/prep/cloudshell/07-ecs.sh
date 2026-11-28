#!/usr/bin/env bash
# Task 2: log group, cluster, task definition, schema migration task, service.
#   ./07-ecs.sh <IMAGE_TAG>      (the tag must already be in ECR = short commit hash)
# Prerequisites: 01, 03, 04, 05, 06 done; timecapsule-dev-rds is available.
set -euo pipefail; source "$(dirname "$0")/00-env.sh"
IMAGE_TAG="${1:?usage: 07-ecs.sh <IMAGE_TAG>}"
aws ecr describe-images --repository-name "$ECR_REPO" --image-ids imageTag="$IMAGE_TAG" >/dev/null \
    || { echo "image $ECR_REPO:$IMAGE_TAG is not in ECR"; exit 1; }
[ "$ECS_SG" != "None" ] || { echo "run 05-network.sh first"; exit 1; }
TG_ARN="$(aws elbv2 describe-target-groups --names "$TG_NAME" --query 'TargetGroups[0].TargetGroupArn' --output text)"

say "log group $LOG_GROUP (7 days)"
aws logs create-log-group --log-group-name "$LOG_GROUP" \
    --tags Project=timecapsule,Environment=dev,Owner=dumkaguv,Lab=lab8,Name=$P-app-logs 2>/dev/null || echo "exists"
aws logs put-retention-policy --log-group-name "$LOG_GROUP" --retention-in-days 7

say "cluster $CLUSTER (Fargate only, Container Insights off)"
aws ecs create-cluster --cluster-name "$CLUSTER" \
    --capacity-providers FARGATE FARGATE_SPOT \
    --settings name=containerInsights,value=disabled \
    --tags $(tags_ecs "$CLUSTER") --query 'cluster.[clusterName,status]' --output text

say "task definition $TASK_FAMILY with image $IMAGE_TAG"
sed -e "s/<ACCOUNT_ID>/$ACCOUNT_ID/g" -e "s/<IMAGE_TAG>/$IMAGE_TAG/g" \
    "$PREP_DIR/ecs/task-definition.json" > /tmp/lab8-taskdef.json
TD_ARN="$(aws ecs register-task-definition --cli-input-json file:///tmp/lab8-taskdef.json \
    --query taskDefinition.taskDefinitionArn --output text)"
echo "${TD_ARN##*/}"

NET="awsvpcConfiguration={subnets=[$SUBNET_PUBLIC_A,$SUBNET_PUBLIC_B],securityGroups=[$ECS_SG],assignPublicIp=ENABLED}"

say "schema: one-off task 'php bin/init-db.php' with the same image"
TASK="$(aws ecs run-task --cluster "$CLUSTER" --launch-type FARGATE --task-definition "$TD_ARN" \
    --network-configuration "$NET" --started-by lab8-migrate --propagate-tags TASK_DEFINITION \
    --overrides "{\"containerOverrides\":[{\"name\":\"$CONTAINER\",\"command\":[\"php\",\"bin/init-db.php\"],\"environment\":[{\"name\":\"DB_WAIT_SECONDS\",\"value\":\"60\"}]}]}" \
    --query 'tasks[0].taskArn' --output text)"
aws ecs wait tasks-stopped --cluster "$CLUSTER" --tasks "$TASK"
aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$TASK" \
    --query 'tasks[0].{exitCode:containers[0].exitCode,reason:stoppedReason}' --output table
aws logs tail "$LOG_GROUP" --since 15m --log-stream-name-prefix "app/$CONTAINER/${TASK##*/}" | tail -n 5

DEPLOY_CFG="minimumHealthyPercent=100,maximumPercent=200,deploymentCircuitBreaker={enable=true,rollback=true}"
STATUS="$(aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" --query 'services[0].status' --output text 2>/dev/null || true)"
if [ "$STATUS" = "ACTIVE" ]; then
    say "service $SERVICE exists -> update to ${TD_ARN##*/}, desired 2"
    aws ecs update-service --cluster "$CLUSTER" --service "$SERVICE" --task-definition "$TD_ARN" \
        --desired-count 2 --deployment-configuration "$DEPLOY_CFG" --health-check-grace-period-seconds 60 \
        --query 'service.serviceName' --output text
else
    say "service $SERVICE: 2 tasks in public-a + public-b behind $TG_NAME"
    aws ecs create-service --cluster "$CLUSTER" --service-name "$SERVICE" \
        --task-definition "$TD_ARN" --desired-count 2 \
        --launch-type FARGATE --platform-version LATEST \
        --network-configuration "$NET" \
        --load-balancers "targetGroupArn=$TG_ARN,containerName=$CONTAINER,containerPort=80" \
        --health-check-grace-period-seconds 60 \
        --deployment-configuration "$DEPLOY_CFG" \
        --propagate-tags SERVICE --enable-ecs-managed-tags \
        --tags $(tags_ecs "$SERVICE") --query 'service.serviceName' --output text
fi
echo "waiting for the service to become stable (up to 10 min)..."
aws ecs wait services-stable --cluster "$CLUSTER" --services "$SERVICE" && echo stable
bash "$(dirname "$0")/09-status.sh"
