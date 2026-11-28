#!/usr/bin/env bash
# Task 2: DB password of the PostgreSQL user "timecapsule" as a SecureString parameter.
# The value is typed (hidden) - it is never written to a file, a script or the history.
# Standard parameters are free; the AWS managed key aws/ssm encrypts it.
set -euo pipefail; source "$(dirname "$0")/00-env.sh"

read -rsp "Password of DB user 'timecapsule' (input hidden): " DBPW; echo
[ -n "$DBPW" ] || { echo "empty password"; exit 1; }

if aws ssm get-parameter --name "$PARAM_NAME" >/dev/null 2>&1; then
    aws ssm put-parameter --name "$PARAM_NAME" --type SecureString --value "$DBPW" --overwrite >/dev/null
    echo "updated $PARAM_NAME"
else
    aws ssm put-parameter --name "$PARAM_NAME" --type SecureString --value "$DBPW" \
        --description "TimeCapsule dev: password of DB user timecapsule (read by the ECS execution role)" \
        --tags $(tags_kv "$PARAM_NAME") >/dev/null
    echo "created $PARAM_NAME"
fi
unset DBPW
aws ssm describe-parameters --parameter-filters "Key=Name,Values=$PARAM_NAME" \
    --query 'Parameters[0].{name:Name,type:Type,key:KeyId,version:Version,modified:LastModifiedDate}' --output table
