#!/usr/bin/env bash
# Task 2: remove the LR6 Auto Scaling group (already scaled to 0) and its instance-type
# target group. Launch template / AMI / app SG are only listed - delete them separately
# if you decide so (PLAN.md, open questions). Asks before every deletion.
set -euo pipefail; source "$(dirname "$0")/00-env.sh"

say "Auto Scaling group $OLD_ASG"
aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$OLD_ASG" \
    --query 'AutoScalingGroups[0].{name:AutoScalingGroupName,min:MinSize,desired:DesiredCapacity,max:MaxSize,instances:length(Instances)}' --output table
read -rp "Delete $OLD_ASG (and its instances, if any)? [y/N] " a
if [ "$a" = "y" ]; then
    aws autoscaling delete-auto-scaling-group --auto-scaling-group-name "$OLD_ASG" --force-delete
    echo "deleting..."
    while [ "$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$OLD_ASG" \
            --query 'length(AutoScalingGroups)' --output text)" != "0" ]; do sleep 10; done
    echo "deleted"
fi

say "old target group $OLD_TG (type instance - Fargate cannot use it)"
OLD_TG_ARN="$(aws elbv2 describe-target-groups --names "$OLD_TG" --query 'TargetGroups[0].TargetGroupArn' --output text 2>/dev/null || echo None)"
if [ "$OLD_TG_ARN" != "None" ]; then
    read -rp "Delete target group $OLD_TG? [y/N] " a
    if [ "$a" = "y" ]; then aws elbv2 delete-target-group --target-group-arn "$OLD_TG_ARN" && echo deleted; fi
fi

say "left from LR6 (decide yourself)"
aws ec2 describe-launch-templates --filters Name=launch-template-name,Values=$P-app-lt \
    --query 'LaunchTemplates[].LaunchTemplateName' --output text
aws ec2 describe-images --owners self --filters Name=name,Values=$P-app-lab6 \
    --query 'Images[].[Name,ImageId,BlockDeviceMappings[0].Ebs.SnapshotId]' --output text
aws autoscaling describe-auto-scaling-groups --query 'length(AutoScalingGroups)' --output text | sed 's/^/Auto Scaling groups left: /'
