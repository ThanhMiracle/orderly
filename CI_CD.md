# Orderly CI/CD and Bash scripts

Orderly has two GitHub Actions pipelines. The application pipeline tests and builds the backend and web images, publishes them to the target environment’s Amazon ECR repositories, and deploys them to private EC2 through AWS Systems Manager (SSM). The Terraform pipeline validates the AWS configuration and runs infrastructure plans and applies on manual dispatch. Terraform provisions the resources and roles that the application pipeline uses.

```mermaid
flowchart LR
    PR[Pull request] --> Verify[Verify, build and scan]
    Branch[Environment branch workflow] --> Verify
    Verify -->|Branch run| ECR[Publish the verified images to ECR]
    ECR -->|Automatic dev or manual deploy| Rollout[GitHub runner coordinates rollout]
    Rollout -->|SSM Run Command| EC2[EC2 runs Docker Compose]
    Rollout -->|After readiness and ALB checks| History[Parameter Store stable and previous releases]
    TF[Terraform workflow] --> Validate[Validate configuration]
    Validate -->|Manual plan and reviewed apply| Infra[AWS infrastructure and IAM roles]
    Infra --> ECR
    Infra --> EC2
```

## Application pipeline

### Triggers and branch rules

| Trigger | Workflow | What runs |
| --- | --- | --- |
| Pull request | [Orderly verification and release](.github/workflows/orderly.yml) | Verification, image builds, and scans. The workflow can upload security reports. |
| Push to `dev` | [Orderly CI/CD · dev](.github/workflows/dev.yml) | Verify, publish to dev ECR, and deploy automatically to the single dev EC2 instance. |
| Push to `staging` | [Orderly CI/CD · staging](.github/workflows/staging.yml) | Verify and publish to staging ECR. |
| Push to `main` | [Orderly CI/CD · production](.github/workflows/production.yml) | Verify and publish to production ECR. |
| Manual run of an environment’s CI/CD workflow | The corresponding workflow above | Verify and publish a new release. The `deploy` input defaults to `true` for dev and `false` for staging and production. Staging and production also expose `initialize` for an empty fleet. |
| Manual run of **Deploy Orderly** | [Deployment workflow](.github/workflows/deploy.yml) | Deploy an existing published release, roll back, seed, or repair on the target’s branch. |

The three environment workflows call `orderly.yml`. Its branch guard maps `dev` to `dev`, `staging` to `staging`, and `production` to `main`. App workflow pushes have no path filter, so a docs-only push to one of those branches follows the same trigger rules. Each environment builds and publishes its own release pair.

### Verify, build, and publish

1. **Validate the project.** The `verify` job takes a full Git checkout for the history scan. It renders the two EC2 Compose files with the migration profile and dummy values, runs ShellCheck on the application `.sh` scripts, runs Ruff for selected syntax and undefined-name errors, and runs the Python release-orchestration unit tests.
2. **Test the application.** GitHub starts PostgreSQL 16 and Redis 7 service containers and waits for their health checks. The backend tests run inside `python:3.12-slim` on the host network with read-only source and connections to those services. Frontend tests run through `npm test` (`node --test`) inside `node:22-alpine`.
3. **Build and scan.** Docker builds `orderly-backend` and `orderly-web` once per attempt and runs `nginx -t` against the built web image. Gitleaks scans Git history. Trivy scans application dependencies and both images and produces a CycloneDX software bill of materials (SBOM) for each image. The scan scripts and their exit conditions are documented below. The security report upload runs even after failure and retains available reports for 30 days.
4. **Pass the exact images to publishing.** Branch runs save the two images in `images.tar`, upload it as `images-<attempt>` for one day, and pass the tag and artifact name to `publish`. The tag is `<40-character-git-sha>-<github-run-id>-<run-attempt>`.
5. **Publish by environment.** The `publish` job loads that tarball in `publish-<target>`. It gets AWS credentials through GitHub OIDC and the publisher role, checks the destination, logs Docker into ECR, and runs `publish.py`. The script validates that each repository uses immutable tags, pushes the backend and web under the same release ID, and prints both digest references after both pushes succeed. If the first push succeeds and the second fails, that tag is incomplete. A new full CI attempt produces a new release ID.

See the [reusable workflow](.github/workflows/orderly.yml), [publish.py](application/scripts/publish.py), and [release_settings.py](application/scripts/release_settings.py).

### Deployment operations

| Operation | Where it runs | Inputs and effect |
| --- | --- | --- |
| `deploy` | Dev, staging, production | Give the release ID from that environment’s publish summary. A new fleet needs `initialize=true`, zero healthy ALB targets, and no saved stable release. Dev’s first release follows the single-host path. |
| `rollback` | Dev, staging, production | Restores the previous stable release using its original image digests and application-config secret version. Production requires the previous release ID as confirmation. Dev and staging accept a blank release or require a supplied ID to match. Rollback skips migrations and seeding. Database changes already applied remain in place. |
| `seed` | Dev and staging | Leave `release` blank. The runner smoke-tests the stable release, then invokes its backend image to fill missing sample data using the pinned application config. |
| `repair` | Staging and production | Leave `release` blank. The runner validates any serving instances, then installs the verified stable release on empty replacement instances. Parameter Store can supply the stable release when all instances were replaced. Repair skips migration and seed. |

The deployment job refuses a stale workflow commit by comparing `GITHUB_SHA` with the current branch head. Production additionally requires an approval for the `production` GitHub Environment from someone other than the workflow actor. A new production deploy also requires a release built from the current `main` commit and an HTTPS `PRODUCTION_DRILL_EVIDENCE` URL. The script checks the URL prefix. GitHub environment protections and the reviewer’s assessment of the evidence are configured outside the workflow.

Deployments share the `orderly-<target>` concurrency group with Terraform for the same target, with `cancel-in-progress: false`. The job assumes a separate OIDC deployment role. If the job fails after receiving AWS credentials, its final shell step sends an SNS alert with the GitHub run and CloudWatch links. [Deployment workflow](.github/workflows/deploy.yml)

### How a rollout moves through AWS

1. **Resolve and verify the release.** The runner’s `rollout.py` resolves both immutable ECR tags into image digests and retrieves the two Compose files and SQL migration checksums from the Git commit embedded in the release ID. For a new deploy it pins the application configuration secret’s `AWSCURRENT` version. It compares manifests reported by EC2 with the saved deployment history, ECR, and Git. A disagreement stops the run. When Parameter Store has no history, it can use verified local manifests from an older installation.
2. **Migrate once before updating hosts.** New deploys check that earlier migration files still have their recorded content. The first node runs the one-off `migrate` service before the application is switched. That service runs `orderly.migrate` and then `orderly.seed`. The migration code takes a PostgreSQL advisory lock and tracks applied filenames in `schema_migrations`. The current seed command fills demo data for dev and staging and ensures the admin account is ready in production. On an existing fleet, the runner then checks that the old release still serves and can query its menu against the migrated schema.
3. **Apply on EC2 through SSM.** The runner sends the host Bash script and its arguments using `AWS-RunShellScript`, polls each command, and sends output to the environment’s CloudWatch log group. Dev recreates containers on its single host, so it can briefly interrupt traffic. Staging and production require a stable Auto Scaling group (ASG) with at least two healthy EC2 instances across two Availability Zones, spare serving capacity, and RDS point-in-time recovery. A normal fleet deploy drains each target from the Application Load Balancer (ALB) for up to 390 seconds, applies the release, puts the target back, and waits up to 240 seconds for it to become healthy before moving on. Initialization drains any unready registrations before starting the first release.
4. **Verify the public release.** The runner checks the web page, `/api/ready`, and `/api/menu` through the ALB. A new staging deploy also creates a guest order, verifies its pending state, and cancels it. Fleet rollouts check CloudWatch alarms, target health, and the release version during an observation window of 180 seconds by default and at least 120 seconds. Each host also gets a final local check. Production checks use read-only HTTP requests and the worker probe.
5. **Record success or recover.** After verification, the runner updates `stable` and `previous` together at `/orderly/<ecr-repository-prefix-without-registry>/deployments` in SSM Parameter Store. The record holds release and deployment IDs, digest references, a Compose checksum, and the config secret ID and version. A redeploy of the same release and config version preserves the previous rollback slot. On a confirmed error during the rollout, the runner attempts to restore touched hosts in reverse order when a stable release exists. On an ambiguous SSM result or failed recovery, the runner stops so the in-flight command and fleet can be reconciled before a retry.

The release Compose overlay removes the build directives and automatic migration dependencies from the base EC2 Compose file. EC2 runs the two image digests that the runner resolved. Nginx serves the built web app and proxies to `api-a` and `api-b`. The backend image also runs the worker and the one-off migration service. Backend processes load the pinned app configuration from Secrets Manager and fetch the current database credentials from the separate secret referenced by that configuration. An app rollback reuses the pinned app configuration and the database secret’s current credentials.

See [rollout.py](application/scripts/rollout.py), [release_history.py](application/scripts/release_history.py), [EC2 Compose](application/docker-compose.ec2.yml), [release overlay](application/docker-compose.release.yml), [load_secrets.py](application/backend/load_secrets.py), and [deployment setup](.github/DEPLOYMENT.md).

## Application Bash scripts

### `install-scanners.sh`

The GitHub runner calls this with `$RUNNER_TEMP/scanners` as the destination. `install_scanner` downloads a pinned Linux x86-64 archive with curl retries, verifies its SHA-256 against the value in the script, extracts the named binary, and removes the archive. It installs Gitleaks `8.30.1` and Trivy `0.77.0`. CI adds the destination to `PATH` for the scan step. [Script](application/scripts/install-scanners.sh)

### `scan.sh`

Runs from `application/` and writes to `reports/`. Gitleaks scans the parent Git repository and redacts detected secret values in `gitleaks.json`. Trivy writes `dependencies.json`, `backend.json`, and `web.json` for High and Critical vulnerability findings. The filesystem scan includes dev dependencies and skips `reports/`. Both images, selected by `RELEASE_TAG`, also get `.cdx.json` SBOMs. The script accumulates failures so it can still produce reports after an earlier command fails. A secret finding, scan or report-processing error, or High/Critical finding with a listed fix makes the job fail. Findings without a listed fix remain in the reports. [Script](application/scripts/scan.sh)

### `send-release.sh`

This is the GitHub runner’s deployment entry point. It requires the AWS region, ECR prefix, config secret ID, ALB URL and log group. Dev requires `EC2_INSTANCE_ID`. Staging and production require `ASG_NAME`, `TARGET_GROUP_ARN`, `ROLLOUT_ALARMS`, and `DB_IDENTIFIER`. For the fleet environments it accepts HTTPS or the AWS-provided ALB DNS name over HTTP. Production requires demo seeding to be disabled and checks that a drill evidence value is present for `deploy`. Its last command, `exec python3 scripts/rollout.py`, replaces the Bash process with the Python orchestrator. [Script](application/scripts/send-release.sh)

### `deploy-ec2.sh`

`rollout.py` sends this script over SSM and invokes it as root. It receives five arguments in order, namely AWS region, application environment, mode, log group, and a Base64-encoded deployment manifest (or `-` for `current` and `previous`). The script disables command tracing and automatic Compose `.env` loading, uses `umask 077` for private local files, and takes a host-level `flock` on `/opt/orderly/deploy.lock` with a 60-second wait. [Script](application/scripts/deploy-ec2.sh)

| Mode | What the script does |
| --- | --- |
| `current` / `previous` | Read manifest metadata under `/opt/orderly/releases` via the `current` symlink and its `previous` entry. Return JSON or `null` so the runner can reconstruct and verify the release. |
| `migrate` | Pull the pinned images, then run the migration-profile `migrate` container once with `--no-deps`. The Compose command runs migrations followed by seed. |
| `seed` | Pull the pinned backend and override the migration container’s command with `python -m orderly.seed`. Staging gets the legacy `--staging-menu` flag, which the current seeder accepts. Production rejects this mode. |
| `apply` | Save the manifest and Compose files under `releases/<run-id>-<attempt>`, validate the rendered Compose project, and pull both digests. Give the worker up to 60 seconds to stop and recreate `api-a`, `api-b`, `worker`, and `web` with `--no-build --pull never`. |
| `check` | Assert that `current` points to the expected deployment directory and run the local readiness checks again. |

For `migrate`, `seed`, `apply`, and `check`, the script gets the EC2 instance ID through IMDSv2, decodes and validates the manifest, and verifies the checksum of the two Compose files. It reads the pinned secret version to obtain `APP_PORT` and validate the region and production settings. Pull modes use an ECR login stored in a temporary Docker config, which is removed with the scratch directory on exit.

During `apply`, the script tries readiness for up to roughly three minutes. It asks both API containers and Nginx for `/api/ready` and checks the reported release ID. It also loads the menu directly from PostgreSQL through the new application code and runs the worker probe. After these pass, it creates `/tmp/orderly-ready` inside `web` so Nginx’s `/alb-ready` can respond successfully, atomically updates the local `current` symlink, and keeps the three most recent local deployment directories. Cleanup removes only image references found in older manifests and absent from those three retained deployments. The GitHub runner coordinates restoration by invoking `apply` again with the prior manifest.

## Terraform pipeline

The [Terraform workflow](.github/workflows/terraform.yml) runs on pull requests and on pushes to `dev`, `staging`, or `main` when `terraform/terraform/**` or the Terraform workflow changes. It also supports manual `plan` and `apply` for `dev`, `staging`, `production`, and `shared`. Manual runs use the matching branch for dev and staging and `main` for production and shared.

| Phase | What it does |
| --- | --- |
| `validate` | Install Terraform `1.16.0`, check recursive Terraform formatting, and syntax-check and ShellCheck `scripts/ci-terraform`. `make validate-all` uses a runner-local provider cache and initializes and validates the app, shared, bootstrap, and module roots with backend access disabled. `make test` runs the VPC test with a mock AWS provider. |
| Manual `plan` | Use the `terraform-<target>` GitHub Environment and its Terraform OIDC role. Prepare checksum-verified Docker plugins for app targets, initialize the selected S3 state, create a temporary plan, and write a review digest to the job summary if there are changes. The human-readable plan stays in the job log. |
| Manual `apply` | Take the `plan_sha256` value from a reviewed plan and create a fresh plan. If there are changes, the script compares its digest and checks the current branch head before applying that saved plan. A changed digest or branch head requires a fresh review. A plan with no changes exits successfully without applying. |

All targets use the default Terraform workspace and separate S3 state keys named `<target>/terraform.tfstate` with S3 locking. The `dev/` Terraform root serves dev, staging, and production. The optional `shared/` root manages the account budget and alerts. The separate `oidc/` root registers GitHub’s OIDC provider from an administrator’s machine. [Terraform CI setup](terraform/terraform/CI_CD.md) · [OIDC setup and migration](terraform/terraform/DELIVERY.md#thiết-lập-github-oidc-độc-lập)

### `ci-terraform`

This extensionless Bash script is the manual infrastructure job’s entry point. It sources `common.sh`, checks the GitHub Actions context and target branch, validates `plan` versus `apply`, and selects the root, backend key, and tfvars. For shared it unsets app password variables and rejects the example budget email. For app targets it requires both password variables. It writes staging and production HCL to a private runner temp file and rejects obsolete release-bucket settings. Terraform initializes with the checked-in provider lockfile in read-only mode.

With `terraform plan -detailed-exitcode`, status `0` means no changes, `2` means there are changes, and other statuses fail the job. `plan-digest.py` reads the JSON representation of a complete, applicable plan. It hashes the target, commit, state key and bucket, AWS region and role, selected variable data, and planned output and resource changes, drift, and action invocations. It excludes `db_password` from the variables section. The Bash script removes the temporary binary plan on exit. [ci-terraform](terraform/terraform/scripts/ci-terraform) and [plan-digest.py](terraform/terraform/scripts/plan-digest.py).

### Local Terraform Bash scripts

These scripts support provisioning and operations from `terraform/terraform`, usually through its [Makefile](terraform/terraform/Makefile). GitHub’s infrastructure job calls `ci-terraform` and uses `common.sh` through it.

| Bash script | Entry point | What it does |
| --- | --- | --- |
| [common.sh](terraform/terraform/scripts/common.sh) | Sourced by the Terraform wrappers | Finds the Terraform root, validates the environment (default `dev`), sets `TF_WORKSPACE=default`, and selects the state key, root, plan path, and tfvars. Staging and production keep their backend data and plan under `dev/.terraform/<target>/` while sharing the `dev/` root. It checks for `env/backend.hcl` and, for local app plans and applies, requires readable public and private tfvars. |
| [bootstrap-state](terraform/terraform/scripts/bootstrap-state) | `make bootstrap-state` | Initializes and applies `shared/bootstrap-state` using `env/bootstrap.tfvars`, reads the bucket and region outputs, and atomically writes `env/backend.hcl` via a private temporary file. The bootstrap state is local. |
| [init](terraform/terraform/scripts/init) | `make init ENV=<target>` | Runs `terraform init` in the selected root with the local backend config and the target’s state key. It forwards optional `INIT_ARGS`, such as `-reconfigure`. |
| [plan](terraform/terraform/scripts/plan) | `make plan ENV=<target>` | Removes the old saved plan, loads the target configuration and local secret vars, and saves a new plan using a five-minute state-lock timeout. |
| [apply](terraform/terraform/scripts/apply) | `make apply ENV=<target>` | Shows the saved plan, requires the operator to type `yes`, applies that plan with a five-minute state-lock timeout, and removes it after success. |
| [output](terraform/terraform/scripts/output) | `make output ENV=<target>` | Prints Terraform outputs. On staging it also queries the ASG for current `InService` instance IDs and prints shell-quoted `aws ssm start-session` commands with the selected region and optional AWS profile. |
| [destroy](terraform/terraform/scripts/destroy) | `make destroy ENV=<target>` | Deletes the saved plan and calls `terraform destroy` for the selected root with that target’s variables. It first blocks dev or shared destruction if their state still owns certain legacy delivery resources that require migration between states. This is a local infrastructure teardown path. |

### `docker.sh.tftpl` and the dev SSM bootstrap

Terraform renders [docker.sh.tftpl](terraform/terraform/dev/user-data/docker.sh.tftpl) into EC2 user data when `ec2_install_docker` is enabled. It checks for Amazon Linux 2023 on x86-64, retries package installation from the Amazon Linux repository, and installs Docker and AWS CLI v2. `make prepare-docker` runs [prepare-docker-plugins.py](terraform/terraform/scripts/prepare-docker-plugins.py) to download and checksum the pinned Compose and Buildx binaries. Terraform uploads those binaries to checksum-addressed S3 keys. At boot, the script downloads them, verifies the checksums again, and installs them under `/usr/local/lib/docker/cli-plugins`. It creates the Compose compatibility symlink, sets up `ssm-user` when needed, adds the EC2 and SSM users to the Docker group, enables Docker, and checks both plugin versions.

The non-fleet dev instance also has an inline SSM association in [docker.tf](terraform/terraform/dev/docker.tf) when Docker bootstrap is enabled. Its Bash block waits for cloud-init, checks that Docker is running, verifies both users’ group membership and the installed plugin checksums, and re-runs the rendered bootstrap if those checks fail. New fleet instances can start with Docker ready and still need a release from `deploy` or `repair` before serving.

## GitHub Actions environment setup

In the repository, open **Settings → Environments** and create the names below. Add configuration under **Environment variables** and passwords under **Environment secrets**. Under **Deployment branches and tags**, allow only the listed branch for each Environment. On `production`, enable **Required reviewers** and **Prevent self-review**. The deploy workflow also checks that an independent reviewer approved the run. [GitHub environment setup](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments#creating-an-environment)

| Target | Allowed branch | Publish Environment | Deploy Environment | Terraform Environment |
| --- | --- | --- | --- | --- |
| Dev | `dev` | `publish-dev` | `dev` | `terraform-dev` |
| Staging | `staging` | `publish-staging` | `staging` | `terraform-staging` |
| Production | `main` | `publish-production` | `production` | `terraform-production` |
| Optional account budget | `main` | — | — | `terraform-shared` |

### Publish and deployment variables

After applying infrastructure for a target, run the matching `make output` from `terraform/terraform` with that target’s backend initialized. Copy the keys from `github_publish_variables` into the Publish Environment and the keys from `github_deploy_variables` into the Deploy Environment. Each output belongs to the target selected by `ENV`.

```bash
make output ENV=dev
make output ENV=staging
make output ENV=production
```

| Environment variable | Where to set it | Value to use |
| --- | --- | --- |
| `AWS_REGION` | All six Publish and Deploy Environments | App stack’s AWS region from its output. The repo’s sample configuration uses `ap-southeast-1`. |
| `ECR_REPOSITORY_PREFIX` | All six Publish and Deploy Environments | Full ECR registry and base repository name from the output. The workflow adds `-backend` and `-web`. |
| `AWS_PUBLISH_ROLE_ARN` | `publish-dev`, `publish-staging`, `publish-production` | IAM ARN of that target’s GitHub OIDC publish role. |
| `AWS_DEPLOY_ROLE_ARN` | `dev`, `staging`, `production` | IAM ARN of that target’s GitHub OIDC deploy role. |
| `APP_CONFIG_SECRET_ID` | `dev`, `staging`, `production` | Full ARN of the application configuration secret from the output. EC2 reads the secret value from Secrets Manager. |
| `ALB_URL` | `dev`, `staging`, `production` | Full application base URL from the output, including `http://` or `https://`. |
| `LOG_GROUP` | `dev`, `staging`, `production` | CloudWatch Logs group name used for SSM and container output. |
| `ALERT_TOPIC_ARN` | `dev`, `staging`, `production` | SNS topic ARN for failed deployment alerts. |
| `EC2_INSTANCE_ID` | `dev` | Instance ID of the single dev host, beginning with `i-`. |
| `ASG_NAME` | `staging`, `production` | Auto Scaling group name. |
| `TARGET_GROUP_ARN` | `staging`, `production` | ARN of the ALB target group for the app fleet. |
| `DB_IDENTIFIER` | `staging`, `production` | RDS DB instance identifier used to check point-in-time recovery. |
| `ROLLOUT_ALARMS` | `staging`, `production` | Comma-separated CloudWatch metric alarm names. Copy the value as emitted by Terraform. |
| `MIN_SERVING_TARGETS` | `staging`, `production` | Optional runtime override. Use the Terraform output for the fleet’s capacity requirement. The workflow defaults to `1` when the variable is empty. |
| `OBSERVE_SECONDS` | `staging`, `production` | Optional integer you set in GitHub. Defaults to `180`, with a minimum effective value of `120`. |
| `PRODUCTION_DRILL_EVIDENCE` | `production` | HTTPS URL of the approved drill report. Required for new production deployments. Set it directly in GitHub. |

Publish and deploy use their OIDC role ARNs for AWS credentials and require no user-managed GitHub Actions secrets. GitHub provides the workflow token. [Terraform outputs](terraform/terraform/dev/delivery.tf), [publish job](.github/workflows/orderly.yml), and [deploy job](.github/workflows/deploy.yml).

### Terraform variables and secrets

Each `terraform-*` Environment needs three **Environment variables**.

| Environment variable | Value to use |
| --- | --- |
| `AWS_REGION` | Region of the Terraform S3 backend for the target. Use `region` from `env/backend.hcl` or the bootstrap output `state_region`. |
| `TF_STATE_BUCKET` | S3 bucket name from `env/backend.hcl` or the bootstrap output `state_bucket`. Enter the name without `s3://` or a state key. |
| `AWS_TERRAFORM_ROLE_ARN` | IAM ARN of the target’s Terraform OIDC role. If bootstrap manages it, use the matching `terraform-<target>` entry from `terraform_ci_role_arns`. |

| GitHub Environment | Additional Environment variables | Environment secrets | Terraform configuration |
| --- | --- | --- | --- |
| `terraform-dev` | — | `TF_DB_PASSWORD`, `TF_ADMIN_PASSWORD` | [env/dev.tfvars](terraform/terraform/env/dev.tfvars) |
| `terraform-staging` | `ENV_TFVARS` | `TF_DB_PASSWORD`, `TF_ADMIN_PASSWORD` | Paste the complete staging HCL, with `environment = "staging"`, into `ENV_TFVARS`. You can use your local `env/staging.tfvars` if you manage the stack locally. |
| `terraform-production` | `ENV_TFVARS` | `TF_DB_PASSWORD`, `TF_ADMIN_PASSWORD` | Paste the complete production HCL, with `environment = "production"`, into `ENV_TFVARS`. Start from [env/production.tfvars.example](terraform/terraform/env/production.tfvars.example) when setting up the target. |
| `terraform-shared` | — | — | [env/shared.tfvars](terraform/terraform/env/shared.tfvars). Replace the example budget email before running the workflow. |

`TF_DB_PASSWORD` holds the environment’s RDS PostgreSQL master password. `TF_ADMIN_PASSWORD` holds the Orderly administrator password and Terraform requires 16–128 characters. Enter raw password values as secrets, without HCL assignment syntax. Keep `ENV_TFVARS` to non-secret HCL settings. The manual `plan_sha256` field is a workflow input copied from the reviewed plan summary. [Terraform workflow](.github/workflows/terraform.yml), [ci-terraform](terraform/terraform/scripts/ci-terraform), and [admin password definition](terraform/terraform/dev/secrets.tf).

On the machine that manages bootstrap state, these read-only commands show the backend and role values when the bootstrap stack has been applied. With pre-existing roles, use their IAM ARNs instead. [Bootstrap role outputs](terraform/terraform/shared/bootstrap-state/terraform-ci.tf)

```bash
terraform -chdir=shared/bootstrap-state output -raw state_region
terraform -chdir=shared/bootstrap-state output -raw state_bucket
terraform -chdir=shared/bootstrap-state output terraform_ci_role_arns
```

## Inline shell commands and where to find results

The workflow `run:` blocks are shell commands too. In `orderly.yml` they enforce the branch, validate and test, build and scan, export and load the image tarball, and invoke the publishing tools. The backend test container uses `sh -ec` to install test dependencies and run Pytest. In `deploy.yml` the inline checks validate dispatch inputs, confirm branch head and production approval through `gh` and `jq`, then invoke `send-release.sh` and notify SNS on failure. In `terraform.yml` they validate manual inputs, run the formatting and test targets, check required AWS settings, prepare plugins, and invoke `ci-terraform`. The Terraform Makefile uses Bash for its `validate-all` loop. The EC2 Compose migration service uses `sh -ec` to run its two Python commands in order and stop if migration fails.

| What you’re looking for | Where it appears |
| --- | --- |
| Why verification or scanning stopped | The `verify` job log and any available `security-<attempt>` artifact. |
| Which release can be deployed | The publish summary lists the release ID and both ECR digests for that environment. |
| Which release is stable and which one can be restored | The deploy summary and the environment’s Parameter Store record. The manifest under `/opt/orderly/current` shows what each EC2 host last marked ready. |
| Which host failed and why | The rollout log lists instance IDs, SSM command IDs, and modes. Use the corresponding SSM result and CloudWatch log group to read host output. |
| Which Terraform change was reviewed | The manual plan job log shows the changes and its summary provides `plan_sha256`. |

See [deployment setup and recovery](.github/DEPLOYMENT.md) for the complete GitHub variable and IAM inventory and [Terraform delivery setup](terraform/terraform/DELIVERY.md) for infrastructure provisioning. The [older two-script guide](Orderly_CD_Bash_Scripts.md) covers the earlier single-host implementation.
