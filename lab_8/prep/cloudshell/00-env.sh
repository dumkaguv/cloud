# Common settings for the Lab 8 CloudShell scripts. Do not run - source it:
#   cd ~/lab8/cloudshell && source ./00-env.sh
# Upload prep/ as a zip (CloudShell: Actions -> Upload file), then: unzip prep.zip -d ~/lab8
# All output that may contain ARNs goes through "mask" (account number -> <acct>).

export AWS_REGION=eu-central-1 AWS_DEFAULT_REGION=eu-central-1 AWS_PAGER=""
PREP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
P=timecapsule-dev

mask() { sed 's/[0-9]\{12\}/<acct>/g'; }
say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"

# Names (convention of LR3-LR7: <project>-<env>-<what>)
ECR_REPO=$P-app
CLUSTER=$P-cluster
SERVICE=$P-service
TASK_FAMILY=$P-app
CONTAINER=app
LOG_GROUP=/ecs/$P-app
TG_NAME=$P-ecs-tg
ALB_NAME=$P-alb
ECS_SG_NAME=$P-ecs-sg
EXEC_ROLE=$P-ecs-execution-role
TASK_ROLE=$P-ecs-task-role
GH_ROLE=$P-github-deploy
GH_REPO=dumkaguv-cloud/timecapsule
PARAM_NAME=/timecapsule/dev/db-password
OLD_ASG=$P-asg
OLD_TG=$P-tg

# Tags in the three syntaxes AWS CLI uses
tags_kv()   { echo "Key=Project,Value=timecapsule Key=Environment,Value=dev Key=Owner,Value=dumkaguv Key=Lab,Value=lab8 Key=Name,Value=$1"; }
tags_ecs()  { echo "key=Project,value=timecapsule key=Environment,value=dev key=Owner,value=dumkaguv key=Lab,value=lab8 key=Name,value=$1"; }
tags_spec() { echo "ResourceType=$1,Tags=[{Key=Project,Value=timecapsule},{Key=Environment,Value=dev},{Key=Owner,Value=dumkaguv},{Key=Lab,Value=lab8},{Key=Name,Value=$2}]"; }

# Replace <ACCOUNT_ID> in a JSON template, print the path of the rendered copy.
render() { local out; out="/tmp/lab8-$(basename "$1")"; sed "s/<ACCOUNT_ID>/$ACCOUNT_ID/g" "$1" > "$out"; echo "$out"; }

# Existing network from LR3/LR6 (looked up by Name tag / group name, never hard-coded).
VPC_ID="$(aws ec2 describe-vpcs --filters Name=tag:Name,Values=$P-vpc --query 'Vpcs[0].VpcId' --output text)"
subnet() { aws ec2 describe-subnets --filters Name=vpc-id,Values="$VPC_ID" Name=tag:Name,Values="$1" --query 'Subnets[0].SubnetId' --output text; }
sg_id()  { aws ec2 describe-security-groups --filters Name=vpc-id,Values="$VPC_ID" Name=group-name,Values="$1" --query 'SecurityGroups[0].GroupId' --output text; }
SUBNET_PUBLIC_A="$(subnet $P-public-a)"
SUBNET_PUBLIC_B="$(subnet $P-public-b)"
ALB_SG="$(sg_id $P-alb-sg)"
RDS_SG="$(sg_id $P-rds-sg)"
ECS_SG="$(sg_id $ECS_SG_NAME)"      # "None" until 05-network.sh created it

echo "account=<acct> region=$AWS_REGION vpc=$VPC_ID public-a=$SUBNET_PUBLIC_A public-b=$SUBNET_PUBLIC_B"
echo "alb-sg=$ALB_SG rds-sg=$RDS_SG ecs-sg=$ECS_SG prep=$PREP_DIR"
