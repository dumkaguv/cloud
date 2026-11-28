#!/usr/bin/env bash
# Local validation of the proposed image (Lab 8, task 1) WITHOUT touching the app repo.
# Run in Git Bash with Docker Desktop running:
#
#   bash /d/labs/aws/lab_8/prep/local-build-test.sh [path-to-app-repo]
#
# 1. Copies the app working tree (without .git, vendor, .env) to a temp folder. docs/ (~14 MB
#    of screenshots) is copied on purpose: the ORIGINAL .dockerignore lets it into the image.
# 2. Overlays prep/docker/* as Dockerfile, .dockerignore, docker/*.
# 3. Builds the ORIGINAL Dockerfile and the PROPOSED one for linux/amd64, prints sizes.
# 4. Runs ci/smoke-test.sh against the proposed image (PostgreSQL in a second container).
# Nothing is pushed anywhere.
set -euo pipefail
export MSYS_NO_PATHCONV=1

PREP="$(cd "$(dirname "$0")" && pwd)"
APP="${1:-/d/labs/aws/lab_2/open_capsules_php_functional}"
WORK="$(mktemp -d)"
VERSION="local$(date +%H%M)"
trap 'rm -rf "$WORK"' EXIT

docker info >/dev/null 2>&1 || { echo "Docker daemon is not running (start Docker Desktop first)." >&2; exit 1; }

echo "== copy $APP -> $WORK (read-only source)"
tar -C "$APP" --exclude=.git --exclude=vendor --exclude=.env \
    --exclude='storage/uploads/*' --exclude='storage/sessions/*' -cf - . | tar -C "$WORK" -xf -
mkdir -p "$WORK/storage/uploads" "$WORK/storage/sessions"

echo "== build ORIGINAL Dockerfile"
start=$(date +%s)
docker build --platform linux/amd64 -t timecapsule:orig "$WORK"
echo "original build took $(( $(date +%s) - start ))s"

echo "== overlay proposal"
cp "$PREP/docker/Dockerfile" "$WORK/Dockerfile"
cp "$PREP/docker/.dockerignore" "$WORK/.dockerignore"
cp "$PREP/docker/entrypoint.sh" "$PREP/docker/php.ini" "$PREP/docker/vhost.conf" \
   "$PREP/docker/apache-tuning.conf" "$WORK/docker/"
if [ -f "$PREP/app-patches/apply-footer-version.sh" ]; then
    bash "$PREP/app-patches/apply-footer-version.sh" "$WORK" \
        || echo "WARN: footer patch did not apply cleanly (layout.php changed meanwhile)"
fi

echo "== build PROPOSED Dockerfile (APP_VERSION=$VERSION)"
start=$(date +%s)
docker build --platform linux/amd64 --build-arg APP_VERSION="$VERSION" -t timecapsule:proposed "$WORK"
echo "proposed build took $(( $(date +%s) - start ))s"

echo "== image sizes"
docker image ls --format 'table {{.Repository}}:{{.Tag}}\t{{.Size}}' | grep -E 'REPOSITORY|timecapsule:(orig|proposed)'
docker image inspect timecapsule:proposed --format 'proposed: {{.Size}} bytes uncompressed, {{len .RootFS.Layers}} layers, arch {{.Architecture}}'

echo "== PHP modules / config in proposed image"
docker run --rm --entrypoint php timecapsule:proposed -m | grep -iE '^(pdo_pgsql|Zend OPcache)$'
docker run --rm --entrypoint php timecapsule:proposed -r 'echo "variables_order=", ini_get("variables_order"), " opcache.validate_timestamps=", ini_get("opcache.validate_timestamps"), PHP_EOL;'
docker run --rm --entrypoint apache2ctl timecapsule:proposed -t

echo "== smoke test of the proposed image"
bash "$PREP/ci/smoke-test.sh" timecapsule:proposed "$VERSION"
