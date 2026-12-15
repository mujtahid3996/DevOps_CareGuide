#!/usr/bin/env bash
# Usage: deploy.sh <image-tag>. Rolls back if /health fails.
set -euo pipefail

# shellcheck source=/dev/null
source /etc/careguide.env

TAG="${1:?usage: deploy.sh <image-tag>}"
NEW="$IMAGE_REPO:$TAG"
NAME=careguide

run() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run -d --name "$NAME" --restart unless-stopped \
    -p 80:8080 --memory 128m --cpus 0.5 --read-only \
    -e APP_ENV="$APP_ENV" \
    --log-driver awslogs \
    --log-opt awslogs-region="$REGION" \
    --log-opt awslogs-group="$LOG_GROUP" \
    "$1"
}

healthy() {
  for _ in $(seq 1 15); do
    curl -fsS --max-time 2 http://127.0.0.1/health >/dev/null && return 0
    sleep 2
  done
  return 1
}

PREVIOUS=$(docker inspect -f '{{.Config.Image}}' "$NAME" 2>/dev/null || true)
docker pull "$NEW"

if run "$NEW" && healthy; then
  echo "Deployed $NEW"
  exit 0
fi

echo "Health check failed for $NEW"
if [[ -n "$PREVIOUS" ]]; then
  echo "Rolling back to $PREVIOUS"
  run "$PREVIOUS"
  healthy && echo "Rollback succeeded"
fi
exit 1
