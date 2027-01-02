#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 || "$1" == latest || ! "$1" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,79}$ ]]; then
  echo "Usage: $0 <version tag matching artifact_tag>" >&2
  exit 2
fi
tag=$1
here=$(cd "$(dirname "$0")/.." && pwd)
root=$(dirname "$here")
registry=$(terraform -chdir="$here" output -raw registry_id)
bucket=$(terraform -chdir="$here" output -raw static_bucket)
[[ "$registry" =~ ^[a-z0-9]+$ && "$bucket" =~ ^[a-z0-9.-]+$ ]] || exit 2
export DOCKER_CONFIG
DOCKER_CONFIG=$(mktemp -d)
chmod 700 "$DOCKER_CONFIG"
static_dir=$(mktemp -d)
collector=
cleanup() {
  if [[ -n "$collector" ]]; then docker rm -f "$collector" >/dev/null 2>&1 || true; fi
  docker logout cr.yandex >/dev/null 2>&1 || true
  rm -rf -- "$DOCKER_CONFIG" "$static_dir"
}
trap cleanup EXIT
yc iam create-token | docker login --username iam --password-stdin cr.yandex >/dev/null
docker build --platform linux/amd64 -t "cr.yandex/$registry/dndinfo-app:$tag" "$root/DnDInfo"
docker build --platform linux/amd64 -t "cr.yandex/$registry/dnd-dice:$tag" "$here/serverless"
docker push "cr.yandex/$registry/dndinfo-app:$tag"
docker push "cr.yandex/$registry/dnd-dice:$tag"
# Build static assets (including Django admin CSS) without any real app secret or DB.
collector=$(docker create --env SECRET_KEY=build-static-only-not-a-secret \
  --env "STATIC_URL=https://storage.yandexcloud.net/$bucket/static/" \
  --entrypoint python "cr.yandex/$registry/dndinfo-app:$tag" manage.py collectstatic --noinput)
docker start -a "$collector"
test "$(docker inspect -f '{{.State.ExitCode}}' "$collector")" = 0
docker cp "$collector:/app/staticfiles/." "$static_dir/"
yc storage s3 cp --recursive --no-follow-symlinks "$static_dir/" "s3://$bucket/static/"
