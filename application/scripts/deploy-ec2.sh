#!/usr/bin/env bash
# Executed as root by SSM on the Amazon Linux host.
set -euo pipefail
set +x
umask 077

region=${1:?AWS region is required}
tag=${2:?Release tag is required}
prefix=${3:?ECR repository prefix is required}
seed_override=${6:-}
secret_id=${7:-}

if [[ -z "$secret_id" ]]; then
  echo "APP_CONFIG_SECRET_ID is required (argument 7)." >&2
  exit 78
fi
[[ "$tag" =~ ^(v0\.(0|[1-9][0-9]*)|[0-9a-f]{40}-[0-9]+-[0-9]+)$ ]]
case "$seed_override" in
  true|false|"") ;;
  *) echo "SEED_DEMO_DATA must be true or false." >&2; exit 1 ;;
esac

export AWS_REGION="$region" AWS_DEFAULT_REGION="$region" APP_CONFIG_SECRET_ID="$secret_id"
export COMPOSE_DISABLE_ENV_FILE=1
unset COMPOSE_ENV_FILES

mkdir -p /opt/orderly
cd /opt/orderly
exec 9>deploy.lock
flock -w 30 9

previous=""
legacy_rollback=false
if [[ -L current ]]; then
  previous=$(basename "$(readlink current)")
  if ! grep -q 'APP_CONFIG_SECRET_ID' current/docker-compose.ec2.yml; then
    legacy_rollback=true
  fi
fi

# Compose needs the web port before containers start. Pin the same config
# version for all backend entrypoints, even if Terraform publishes an update.
if ! config_exports=$(
  aws secretsmanager get-secret-value --region "$region" --secret-id "$secret_id" \
    --output json --no-cli-pager |
    python3 -c '
import json
import re
import sys

try:
    response = json.load(sys.stdin)
    config = json.loads(response["SecretString"])
    version = response["VersionId"]
except (KeyError, TypeError, ValueError):
    sys.exit("Invalid application secret response.")
if not isinstance(config, dict):
    sys.exit("Application secret must contain a JSON object.")
if not isinstance(version, str) or not version or any(c in version for c in "\r\n\0"):
    sys.exit("Missing or invalid application secret version.")
if config.get("AWS_DEFAULT_REGION") != sys.argv[1]:
    sys.exit("Application region must match the deployment region.")
port = config.get("APP_PORT", "")
if not isinstance(port, str) or not re.fullmatch(r"[0-9]{1,5}", port) or not 1 <= int(port) <= 65535:
    sys.exit("Invalid APP_PORT in application secret.")

# Reject incomplete settings before Compose replaces healthy containers.
legacy_fields = ("APP_SECRET_ID", "MEDIA_BUCKET", "REDIS_URL", "COOKIE_SECURE")
for field in legacy_fields:
    value = config.get(field)
    if not isinstance(value, str) or not value.strip() or any(c in value for c in "\r\n\0"):
        sys.exit(f"Invalid or missing application setting: {field}")
for field in ("COOKIE_SECURE", "SEED_DEMO_DATA"):
    if config.get(field) not in ("true", "false"):
        sys.exit(f"{field} must be true or false.")

print(f"APP_PORT={int(port)}")
print(f"APP_CONFIG_SECRET_VERSION={version}")

# Previous releases required these values during Compose interpolation.
if sys.argv[2] == "true":
    for field in legacy_fields:
        print(f"{field}={config[field]}")
' "$region" "$legacy_rollback"
); then
  exit 78
fi
while IFS= read -r assignment; do
  export "${assignment?}"
done <<< "$config_exports"
unset config_exports assignment

# Empty means the migration entrypoint uses the secret default.
export SEED_DEMO_DATA="$seed_override"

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
    -p orderly-aws \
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
    echo "Restoring $previous with the current database schema and configuration." >&2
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
