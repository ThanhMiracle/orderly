#!/usr/bin/env bash
# Install next to deploy-ec2.sh on the ASG launch template. Run only on first boot.
set -euo pipefail
: "${AWS_REGION:?}" "${APP_ENV:?}" "${RELEASE_BUCKET:?}" "${LOG_GROUP:?}"
[[ "$APP_ENV" == staging || "$APP_ENV" == production ]]
script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
key="$APP_ENV/stable.json"
docker compose version
# A new, empty fleet is initialized explicitly through SSM. Never select a candidate here.
if ! aws s3api head-object --bucket "$RELEASE_BUCKET" --key "$key" --region "$AWS_REGION" >/dev/null; then
  echo "No readable stable release. Keep this target out of service." >&2
  exit 1
fi
exec bash "$script_dir/deploy-ec2.sh" "$AWS_REGION" "$APP_ENV" "$RELEASE_BUCKET" "$key" apply "$LOG_GROUP"
