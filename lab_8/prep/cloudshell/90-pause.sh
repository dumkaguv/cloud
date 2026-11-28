#!/usr/bin/env bash
# End of EVERY session: no running tasks, no ALB (both are billed per hour even when idle).
# Keeps: ECR images, task definitions, service (desired 0), target group, roles, SG.
set -euo pipefail; source "$(dirname "$0")/00-env.sh" >/dev/null

say "service desired 0"
aws ecs update-service --cluster "$CLUSTER" --service "$SERVICE" --desired-count 0 \
    --query 'service.[serviceName,desiredCount]' --output text 2>/dev/null || echo "no service"

say "delete ALB $ALB_NAME"
ALB_ARN="$(aws elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text 2>/dev/null || echo None)"
if [ "$ALB_ARN" != "None" ]; then
    aws elbv2 delete-load-balancer --load-balancer-arn "$ALB_ARN"
    aws elbv2 wait load-balancers-deleted --load-balancer-arns "$ALB_ARN"
    echo "deleted"
else
    echo "no ALB"
fi

say "check"
aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" \
    --query 'services[0].{desired:desiredCount,running:runningCount}' --output text 2>/dev/null || true
aws elbv2 describe-load-balancers --query 'length(LoadBalancers)' --output text | sed 's/^/load balancers left: /'
echo "Not done here: stop timecapsule-dev-rds and bastion; LR7 schedule/trigger as the LR7 rules say."
