#!/usr/bin/env bash
# Task 2: security group of the Fargate tasks.
#   in : TCP 80 only from timecapsule-dev-alb-sg
#   out: TCP 443 to the internet (ECR, S3, DynamoDB, SNS, SSM, CloudWatch Logs - no NAT,
#        tasks get public IPs in public-a/public-b), TCP 5432 only to timecapsule-dev-rds-sg
# plus the matching inbound rule in timecapsule-dev-rds-sg.
set -euo pipefail; source "$(dirname "$0")/00-env.sh"

say "SG $ECS_SG_NAME"
if [ "$ECS_SG" = "None" ]; then
    ECS_SG="$(aws ec2 create-security-group --group-name "$ECS_SG_NAME" --vpc-id "$VPC_ID" \
        --description "TimeCapsule Fargate tasks: HTTP only from the ALB" \
        --tag-specifications "$(tags_spec security-group "$ECS_SG_NAME")" --query GroupId --output text)"
    # replace the default "all traffic out" rule with two narrow ones
    aws ec2 revoke-security-group-egress --group-id "$ECS_SG" \
        --ip-permissions '[{"IpProtocol":"-1","IpRanges":[{"CidrIp":"0.0.0.0/0"}]}]' >/dev/null
    aws ec2 authorize-security-group-egress --group-id "$ECS_SG" --ip-permissions \
        '[{"IpProtocol":"tcp","FromPort":443,"ToPort":443,"IpRanges":[{"CidrIp":"0.0.0.0/0","Description":"AWS APIs over HTTPS"}]}]' >/dev/null
    aws ec2 authorize-security-group-egress --group-id "$ECS_SG" --ip-permissions \
        "[{\"IpProtocol\":\"tcp\",\"FromPort\":5432,\"ToPort\":5432,\"UserIdGroupPairs\":[{\"GroupId\":\"$RDS_SG\",\"Description\":\"PostgreSQL in RDS\"}]}]" >/dev/null
    aws ec2 authorize-security-group-ingress --group-id "$ECS_SG" --ip-permissions \
        "[{\"IpProtocol\":\"tcp\",\"FromPort\":80,\"ToPort\":80,\"UserIdGroupPairs\":[{\"GroupId\":\"$ALB_SG\",\"Description\":\"HTTP from the ALB\"}]}]" >/dev/null
    echo "created $ECS_SG"
else
    echo "exists $ECS_SG"
fi

say "RDS SG: 5432 from $ECS_SG_NAME"
if aws ec2 authorize-security-group-ingress --group-id "$RDS_SG" --ip-permissions \
    "[{\"IpProtocol\":\"tcp\",\"FromPort\":5432,\"ToPort\":5432,\"UserIdGroupPairs\":[{\"GroupId\":\"$ECS_SG\",\"Description\":\"TimeCapsule ECS tasks\"}]}]" \
    >/dev/null 2>&1; then echo "rule added"; else echo "rule already there"; fi

say "ALB SG egress (must allow TCP 80 to 10.16.0.0/16, where the task IPs live)"
aws ec2 describe-security-group-rules --filters Name=group-id,Values="$ALB_SG" \
    --query 'SecurityGroupRules[?IsEgress].{proto:IpProtocol,port:FromPort,cidr:CidrIpv4}' --output table

say "rules of $ECS_SG_NAME"
aws ec2 describe-security-group-rules --filters Name=group-id,Values="$ECS_SG" \
    --query 'SecurityGroupRules[].{egress:IsEgress,proto:IpProtocol,port:FromPort,cidr:CidrIpv4,sg:ReferencedGroupInfo.GroupId}' --output table
