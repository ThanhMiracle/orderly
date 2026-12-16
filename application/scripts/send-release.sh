#!/usr/bin/env bash
set -euo pipefail
: "${AWS_REGION:?}" "${RELEASE_BUCKET:?}" "${APP_CONFIG_SECRET_ID:?}" "${ALB_URL:?}" "${LOG_GROUP:?}"
case "${APP_ENV:?}" in
  dev) : "${EC2_INSTANCE_ID:?}" ;;
  staging|production)
    : "${ASG_NAME:?}" "${TARGET_GROUP_ARN:?}" "${ROLLOUT_ALARMS:?}" "${DB_IDENTIFIER:?}"
    if [[ "$ALB_URL" != https://* && ! "$ALB_URL" =~ ^http://[a-z0-9-]+\.[a-z0-9-]+\.elb\.amazonaws\.com/?$ ]]; then
      echo "Use an HTTPS URL or the AWS-provided ALB DNS URL over HTTP." >&2
      exit 2
    fi
    if [[ "$APP_ENV" == production ]]; then
      [[ "${SEED_DEMO_DATA:-false}" == false ]]
      if [[ "${OPERATION:-deploy}" != rollback ]]; then
        : "${STAGING_DRILL_EVIDENCE:?Record staging rollback, capacity, replacement and PITR drill evidence first}"
      fi
    fi ;;
  *) exit 2 ;;
esac
exec python3 scripts/rollout.py
