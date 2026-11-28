#!/usr/bin/env bash
# Task 1 (option B): build the image in CloudShell from the public GitHub repo and push it
# to ECR. Use it if the first image is not pushed by the pipeline. Needs Docker in CloudShell.
#   ./02-build-push-cloudshell.sh [git-ref, default main]
set -euo pipefail; source "$(dirname "$0")/00-env.sh"
command -v docker >/dev/null || { echo "No docker in this CloudShell - push from the pipeline instead (ECS_DEPLOY_ENABLED unset)."; exit 1; }

REF="${1:-main}"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
git clone --quiet "https://github.com/$GH_REPO.git" "$WORK/app"
git -C "$WORK/app" checkout --quiet "$REF"
TAG="$(git -C "$WORK/app" rev-parse --short=7 HEAD)"
REGISTRY="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
IMAGE="$REGISTRY/$ECR_REPO:$TAG"

say "build $ECR_REPO:$TAG"
docker build --platform linux/amd64 --build-arg APP_VERSION="$TAG" -t "$IMAGE" "$WORK/app" 2>&1 | mask
docker image ls "$IMAGE" --format '{{.Repository}}:{{.Tag}} {{.Size}}' | mask

say "push"
aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY" 2>&1 | mask
if aws ecr describe-images --repository-name "$ECR_REPO" --image-ids imageTag="$TAG" >/dev/null 2>&1; then
    echo "tag $TAG already exists (immutable) - nothing to push"
else
    docker push "$IMAGE" 2>&1 | mask
fi
aws ecr describe-images --repository-name "$ECR_REPO" \
    --query 'sort_by(imageDetails,&imagePushedAt)[].{tag:imageTags[0],pushed:imagePushedAt,bytes:imageSizeInBytes}' --output table
echo "IMAGE_TAG=$TAG"
