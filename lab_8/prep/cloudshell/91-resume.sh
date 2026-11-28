#!/usr/bin/env bash
# Start of a session: the DB must be available first (/health checks the DB, otherwise
# ECS keeps replacing "unhealthy" tasks), then the ALB, then 2 tasks.
set -euo pipefail; source "$(dirname "$0")/00-env.sh" >/dev/null
DB_STATE="$(aws rds describe-db-instances --db-instance-identifier $P-rds --query 'DBInstances[0].DBInstanceStatus' --output text)"
echo "timecapsule-dev-rds: $DB_STATE"
if [ "$DB_STATE" != "available" ]; then
    echo "start the DB first:"
    echo "  aws rds start-db-instance --db-instance-identifier $P-rds && aws rds wait db-instance-available --db-instance-identifier $P-rds"
    exit 1
fi
bash "$(dirname "$0")/06-alb.sh"
aws ecs update-service --cluster "$CLUSTER" --service "$SERVICE" --desired-count 2 --query 'service.desiredCount' --output text
aws ecs wait services-stable --cluster "$CLUSTER" --services "$SERVICE" && echo stable
