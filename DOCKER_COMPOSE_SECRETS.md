# How Orderly reads AWS Secrets Manager with Docker Compose

Docker Compose passes the configuration secret’s ARN, version ID, and AWS Region to the backend containers. When a container starts, its Python entrypoint uses the EC2 IAM role to fetch the configuration and database credentials from AWS Secrets Manager. The EC2 deploy script fetches `APP_PORT` separately because Compose needs the host port before it starts `web`.

## What happens during a deploy

1. **GitHub Actions selects the configuration version.** The GitHub Environment variable `APP_CONFIG_SECRET_ID` contains the ARN of that environment’s app-config secret. The rollout script calls `DescribeSecret` to find the version labeled `AWSCURRENT` and sends the ARN and version ID to EC2 through AWS Systems Manager (SSM). [Rollout script](application/scripts/rollout.py)
2. **EC2 reads the host port.** The deployment script calls `aws secretsmanager get-secret-value` with that version ID, parses the response, and exports `APP_PORT` for Compose. The script disables automatic `.env` loading. Compose uses `APP_PORT` to map the EC2 host port to port `80` in `web`. [EC2 deployment script](application/scripts/deploy-ec2.sh) · [EC2 Compose file](application/docker-compose.ec2.yml)
3. **The backend entrypoint loads settings.** Compose passes `APP_CONFIG_SECRET_ID`, `APP_CONFIG_SECRET_VERSION`, `AWS_DEFAULT_REGION`, and `APP_ENV` to `api-a`, `api-b`, `worker`, and `migrate`. The backend image starts each service through `python /app/load_secrets.py`. The loader uses Boto3 to fetch the pinned app-config version, which holds settings such as `REDIS_URL`, `MEDIA_BUCKET`, and the database secret ARN in `APP_SECRET_ID`. [Backend Dockerfile](application/backend/Dockerfile) · [Secret loader](application/backend/load_secrets.py)
4. **The entrypoint starts the service with its credentials.** The loader reads `database_url` from the database secret and sets `DATABASE_URL` in the process environment before starting the API, worker, or migration command. `docker inspect` shows the inputs Compose supplied. The `web` service serves the frontend and proxies requests to the API without receiving the database URL.

When the seed command needs initial account passwords, it uses the same EC2 role to fetch them from separate seed secrets. [Seed command](application/backend/orderly/seed.py)

## Secret identifiers

| Name | What it points to |
| --- | --- |
| `APP_CONFIG_SECRET_ID` | The ARN of the Orderly app-config secret |
| `APP_CONFIG_SECRET_VERSION` | The AWS version ID of the app-config secret selected for this deploy |
| `APP_SECRET_ID` | The database secret ARN stored **inside** app-config. The database secret is a JSON object with a `database_url` field |

The shared `x-app-env` block in the EC2 Compose file passes settings like these to the backend services.

```yaml
x-app-env: &app-env
  APP_CONFIG_SECRET_ID: ${APP_CONFIG_SECRET_ID:?Set APP_CONFIG_SECRET_ID to the application configuration ARN}
  APP_CONFIG_SECRET_VERSION: ${APP_CONFIG_SECRET_VERSION:-}
  AWS_DEFAULT_REGION: ${AWS_DEFAULT_REGION:?Set AWS_DEFAULT_REGION to the Secrets Manager region}
  APP_ENV: ${APP_ENV:?Set APP_ENV to dev, staging or production}
```

Docker Compose’s own `secrets:` feature mounts values from a host file or environment variable into services. In Orderly, the Python entrypoint makes the AWS API call, so an AWS ARN belongs in `APP_CONFIG_SECRET_ID` under the service environment. [Docker Compose secrets reference](https://docs.docker.com/reference/compose-file/secrets/)

## What needs to be configured

1. **Use the app-config ARN for the target environment.** Terraform creates both secrets. Set the GitHub Environment variable `APP_CONFIG_SECRET_ID` to the `app_config_secret_arn` output from that environment’s Terraform state. The app-config JSON already references the database secret. Use the existing deployment workflow to supply the inputs and run Compose on EC2. [Deployment workflow](.github/DEPLOYMENT.md) · [App-config Terraform](terraform/terraform/dev/app-config.tf)
2. **Attach the EC2 instance profile.** The host AWS CLI and container Boto3 client use temporary credentials from the EC2 IAM role. Terraform grants `secretsmanager:GetSecretValue` for Orderly’s secret ARNs and `kms:Decrypt` through Secrets Manager for the customer-managed key. The containers need access to the EC2 Instance Metadata Service. The Terraform configuration requires IMDSv2 and sets the response hop limit to `2` for Docker networking. [Orderly IAM policy](terraform/terraform/dev/iam.tf) · [Boto3 credential lookup](https://docs.aws.amazon.com/boto3/latest/guide/credentials.html) · [EC2 metadata settings](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-IMDS-new-instances.html)
3. **Allow HTTPS access to Secrets Manager.** This repo creates a Secrets Manager interface VPC endpoint with private DNS. Its security group allows HTTPS from the EC2 security group, and its endpoint policy allows the EC2 role to read the configured Orderly secret ARNs. [Orderly endpoint](terraform/terraform/dev/secrets.tf) · [Endpoint security groups](terraform/terraform/dev/security_groups.tf) · [AWS VPC endpoint documentation](https://docs.aws.amazon.com/secretsmanager/latest/userguide/vpc-endpoint-overview.html)

For daily development, `application/docker-compose.yml` uses local PostgreSQL, Redis, and LocalStack. That stack works without AWS credentials. [Local Compose file](application/docker-compose.yml)

## Verify access on EC2 without printing secret values

To test the **host’s** access, connect to the target EC2 instance with SSM. Replace the placeholders with the Region, app-config ARN, and app-config version ID recorded for the deploy. The current deployment manifest is `/opt/orderly/current/manifest.json` and includes `config_secret_id` and `config_secret_version`. The CLI makes the read and displays only the returned version ID.

```bash
aws secretsmanager get-secret-value \
  --region '<aws-region>' \
  --secret-id '<app-config-arn>' \
  --version-id '<config-secret-version-id>' \
  --query VersionId --output text
```

To test the **container’s** access after a deploy, run the loader inside the running worker. `docker exec` bypasses the image entrypoint, so the command invokes the loader explicitly. It fetches and validates both secrets before printing the fixed success message. It does not start another worker or connect to PostgreSQL.

```bash
worker_id=$(sudo docker ps --filter label=com.docker.compose.project=orderly-aws \
  --filter label=com.docker.compose.service=worker --format '{{.ID}}')

if [ -n "$worker_id" ]; then
  sudo docker exec "$worker_id" python /app/load_secrets.py \
    python -c 'print("Application config and database secret loaded")'
else
  echo 'Orderly worker is not running on this instance.' >&2
fi
```

| Symptom | What to check |
| --- | --- |
| `NoCredentialsError` inside the container | Check the EC2 instance profile and verify that IMDSv2 is reachable from the container with hop limit `2`. |
| `AccessDeniedException` | Check the EC2 role’s `GetSecretValue` permission for the ARN, the VPC endpoint policy, and KMS decrypt permissions. |
| `ResourceNotFoundException` | Check the ARN, AWS Region, and pinned configuration version ID. |
| Connection timeout | Check that private DNS resolves the Secrets Manager endpoint and that its security group allows TCP `443` from EC2. |
| `Unset DATABASE_URL when using Secrets Manager` | Remove the manually supplied `DATABASE_URL` from the EC2 service environment so the loader can set it from the database secret. |

## Apply configuration or credential changes

After applying a Terraform change to app-config, run a new deployment so the workflow selects the new `AWSCURRENT` version and recreates the containers. The host and the backend services use the same pinned app-config version for a given deployment. Rollback reuses the previous release’s pinned app-config version.

The database secret is read at startup without a version ID, so AWS returns `AWSCURRENT`. Running processes keep the database URL they loaded at startup. After rotating the database credentials, recreate the backend containers through the deployment workflow so they fetch the updated URL. A rollback of the app-config version does not roll back the database secret version. [AWS GetSecretValue version behavior](https://docs.aws.amazon.com/secretsmanager/latest/apireference/API_GetSecretValue.html)
