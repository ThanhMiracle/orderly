#!/usr/bin/env bash
# Executed as root by SSM on the Amazon Linux host.
set -euo pipefail
umask 077
region=$1
tag=$2
prefix=$3
[[ "$tag" =~ ^[0-9a-f]{40}-[0-9]+-[0-9]+$ ]]
# A push without a GitHub override uses the existing EC2 .env.aws setting.
case "${6:-}" in
  true|false) export SEED_DEMO_DATA="$6" ;;
  "") ;;
  *) echo "SEED_DEMO_DATA must be true or false." >&2; exit 1 ;;
esac
mkdir -p /opt/orderly
cd /opt/orderly
if [[ ! -s .env.aws ]]; then
  echo "Configure /opt/orderly/.env.aws on EC2 before deploying." >&2
  exit 78
fi
exec 9>deploy.lock
flock -w 30 9

previous=""
if [[ -L current ]]; then
  previous=$(basename "$(readlink current)")
fi
registry=${prefix%%/*}
[[ "$registry" =~ ^[0-9]{12}\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com$ ]]
scratch=$(mktemp -d ./deploy.XXXXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
aws ecr get-login-password --region "$region" |
  docker --config "$scratch" login --username AWS --password-stdin "$registry"
for service in backend web; do
  docker --config "$scratch" pull "$prefix-$service:$tag"
done

mkdir -p "releases/$tag"
printf '%s' "$4" > "releases/$tag/docker-compose.ec2.yml"
printf '%s' "$5" > "releases/$tag/docker-compose.release.yml"
echo "$prefix" > "releases/$tag/image-prefix"

release_compose() {
  local version=$1
  shift
  local repository
  repository=$(<"releases/$version/image-prefix")
  ECR_REPOSITORY_PREFIX="$repository" RELEASE_TAG="$version" APP_VERSION="${version%%-*}" docker compose \
    --env-file /opt/orderly/.env.aws -p orderly-aws \
    -f "releases/$version/docker-compose.ec2.yml" \
    -f "releases/$version/docker-compose.release.yml" "$@"
}

start_release() {
  local version=$1
  release_compose "$version" up -d --no-build --pull never --force-recreate || return 1
  local deadline=$((SECONDS + 120))
  while (( SECONDS < deadline )); do
    # Expand the host and positional argument in the web container.
    # shellcheck disable=SC2016
    if release_compose "$version" exec -T web sh -ec '
      for host in api-a:8000 api-b:8000 127.0.0.1; do
        wget -q -T 5 -O - "http://$host/api/ready" | grep -Fq "\"version\":\"$1\""
      done
    ' sh "${version%%-*}" &&
      release_compose "$version" ps --status running --services | grep -Fxq worker; then
      return 0
    fi
    sleep 3
  done
  return 1
}

release_compose "$tag" config --quiet
if ! start_release "$tag"; then
  echo "Release $tag failed to start or become ready." >&2
  if [[ -n "$previous" && "$previous" != "$tag" ]]; then
    echo "Restoring $previous with the current database schema." >&2
    SEED_DEMO_DATA=false start_release "$previous" || { echo "Rollback failed." >&2; exit 1; }
    echo "Restored $previous." >&2
  fi
  exit 1
fi

ln -sfn "releases/$tag" current.next
mv -Tf current.next current
# Only retire images from the prior successful deployment of this app.
if [[ -n "$previous" && "$previous" != "$tag" ]]; then
  old_prefix=$(<"releases/$previous/image-prefix")
  docker image rm "$old_prefix-backend:$previous" "$old_prefix-web:$previous" || true
fi
