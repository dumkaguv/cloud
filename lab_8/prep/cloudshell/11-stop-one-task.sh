#!/usr/bin/env bash
# Task 2 check: stop ONE running task by hand. ECS starts a replacement; the user stays
# logged in (sessions in DynamoDB, data in RDS, files in S3).
set -euo pipefail; source "$(dirname "$0")/00-env.sh" >/dev/null
TASK="$(aws ecs list-tasks --cluster "$CLUSTER" --service-name "$SERVICE" --desired-status RUNNING --query 'taskArns[0]' --output text)"
[ "$TASK" != "None" ] || { echo "no running tasks"; exit 1; }
aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$TASK" \
    --query 'tasks[0].[taskArn,availabilityZone]' --output text | sed 's#arn:aws:ecs:.*/##' | mask
date -u +"stop at %H:%M:%S UTC"
aws ecs stop-task --cluster "$CLUSTER" --task "$TASK" --reason "Lab 8 task 2: manual stop" \
    --query 'task.desiredStatus' --output text
echo "now: ./09-status.sh (events, new task) and ./10-watch.sh <ALB_DNS>; reload the page in the browser"
