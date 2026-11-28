#!/usr/bin/env bash
# Task 2: target group of type "ip" (Fargate tasks register by IP) + ALB + listener.
# Also used at the start of every session (the ALB is deleted at the end of each one).
# create-target-group / create-load-balancer return the existing resource when called
# again with the same parameters, so the script can be re-run.
set -euo pipefail; source "$(dirname "$0")/00-env.sh"

say "target group $TG_NAME (ip, /health)"
TG_ARN="$(aws elbv2 create-target-group --name "$TG_NAME" --vpc-id "$VPC_ID" \
    --protocol HTTP --port 80 --target-type ip \
    --health-check-protocol HTTP --health-check-path /health --matcher HttpCode=200 \
    --health-check-interval-seconds 10 --health-check-timeout-seconds 5 \
    --healthy-threshold-count 2 --unhealthy-threshold-count 3 \
    --tags $(tags_kv "$TG_NAME") --query 'TargetGroups[0].TargetGroupArn' --output text)"
# The 300 s default draining makes every release 5 minutes longer; requests here take < 1 s.
aws elbv2 modify-target-group-attributes --target-group-arn "$TG_ARN" \
    --attributes Key=deregistration_delay.timeout_seconds,Value=30 >/dev/null
echo "$TG_ARN" | mask

say "load balancer $ALB_NAME"
ALB_ARN="$(aws elbv2 create-load-balancer --name "$ALB_NAME" --type application --scheme internet-facing \
    --subnets "$SUBNET_PUBLIC_A" "$SUBNET_PUBLIC_B" --security-groups "$ALB_SG" \
    --tags $(tags_kv "$ALB_NAME") --query 'LoadBalancers[0].LoadBalancerArn' --output text)"
aws elbv2 wait load-balancer-available --load-balancer-arns "$ALB_ARN"

if [ "$(aws elbv2 describe-listeners --load-balancer-arn "$ALB_ARN" --query 'length(Listeners)' --output text)" = "0" ]; then
    aws elbv2 create-listener --load-balancer-arn "$ALB_ARN" --protocol HTTP --port 80 \
        --default-actions Type=forward,TargetGroupArn="$TG_ARN" --tags $(tags_kv "$ALB_NAME-http") >/dev/null
    echo "listener HTTP:80 -> $TG_NAME created"
fi
ALB_DNS="$(aws elbv2 describe-load-balancers --load-balancer-arns "$ALB_ARN" --query 'LoadBalancers[0].DNSName' --output text)"
echo "ALB_DNS=$ALB_DNS"
