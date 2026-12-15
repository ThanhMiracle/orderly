#!/usr/bin/env bash
# GitHub runner, working directory application/.
set -euo pipefail

# Pass the checked-out Compose files through SSM. Runtime secrets stay on EC2.
parameters=$(jq -n --rawfile script scripts/deploy-ec2.sh \
  --rawfile compose docker-compose.ec2.yml --rawfile override docker-compose.release.yml \
  --arg region "$AWS_REGION" --arg tag "$RELEASE_TAG" --arg prefix "$ECR_REPOSITORY_PREFIX" \
  --arg seed "${SEED_DEMO_DATA:-}" '
    ([$script, "deploy-ec2", $region, $tag, $prefix, $compose, $override, $seed] | @sh) as $args |
    {commands: ["/bin/bash -c " + $args],
     executionTimeout: ["900"]}')
command_id=$(aws ssm send-command --document-name AWS-RunShellScript \
  --instance-ids "$INSTANCE_ID" --timeout-seconds 120 --parameters "$parameters" \
  --query Command.CommandId --output text)
echo "SSM command $command_id"

# Run Command may take a few seconds to register the invocation.
for attempt in {1..210}; do
  if ! result=$(aws ssm get-command-invocation --command-id "$command_id" \
    --instance-id "$INSTANCE_ID" --query '[Status,ResponseCode]' --output text 2>&1); then
    if [[ "$result" == *InvocationDoesNotExist* && "$attempt" -le 6 ]]; then
      sleep 5
      continue
    fi
    echo "$result" >&2
    exit 1
  fi
  read -r status code <<< "$result"
  case "$status" in
    Success) echo "Deployed $RELEASE_TAG"; exit 0 ;;
    Pending|InProgress|Delayed) sleep 5 ;;
    *)
      if [[ "$code" == 78 ]]; then
        echo "::error::Missing or empty /opt/orderly/.env.aws on EC2. Configure it using application/.env.aws.example." >&2
      fi
      echo "Deployment $status (exit $code). See SSM command $command_id for logs." >&2
      exit 1
      ;;
  esac
done
echo "Timed out waiting for SSM command $command_id" >&2
exit 1
