# Orderly CI/CD and Docker Compose on EC2

This guide follows the workflows and scripts in this checkout. It covers application CI/CD, Terraform CI/CD, EC2 bootstrap, Docker Compose, Secrets Manager, and rollback. Paths and behavior below come from the repository. AWS resources and GitHub Environment settings are described as configured by the code.

## 1. The complete path from Git to EC2

```mermaid
flowchart TD
    A["Pull request or environment branch"] --> B["orderly.yml · verify"]
    B --> C["Tests, build two images, scan"]
    C --> D["Export images tar for a release run"]
    D --> E["orderly.yml · publish"]
    E --> F["Push backend and web to ECR"]
    F --> G["deploy.yml · automatic or manual"]
    G --> H["send-release.sh → rollout.py on GitHub runner"]
    H --> I["SSM Run Command → deploy-ec2.sh on EC2"]
    I --> J["Pull images by digest and run Docker Compose"]
    J --> K["Check EC2 readiness and the public ALB"]
    K --> L["Save stable and previous in SSM Parameter Store"]
```

A pull request stops after verification. Terraform follows a separate workflow and provisions the AWS resources the application flow uses. The deployment runner communicates with EC2 through **SSM Run Command**. The SSM Agent starts the shell on the target instance. That shell runs `docker compose` against the Docker daemon on that EC2.

| Workflow or event | Branch | What runs |
| --- | --- | --- |
| Pull request through [orderly.yml](.github/workflows/orderly.yml) | PR | Verification only |
| Push through [dev.yml](.github/workflows/dev.yml) | `dev` | Verify, publish to dev ECR, then deploy to one EC2 |
| Push through [staging.yml](.github/workflows/staging.yml) | `staging` | Verify and publish. A manual run can also deploy to the staging ASG |
| Push through [production.yml](.github/workflows/production.yml) | `main` | Verify and publish. A manual run can also deploy to the production ASG with approval |
| Manual environment workflow | Matching branch | Builds and publishes a new release. The `deploy` input controls whether it also deploys. It defaults to on for dev and off for staging and production |
| Manual [Deploy Orderly](.github/workflows/deploy.yml) | Matching branch | Deploys a published release, rolls back, runs seed, or repairs replacement EC2s |
| [Orderly Terraform](.github/workflows/terraform.yml) | `dev`, `staging`, `main` | Validates Terraform on relevant PRs and pushes. Manual runs can plan or apply infrastructure |

## 2. What the GitHub runner does before deployment

### Verification in `orderly.yml`

The `verify` job runs on an Ubuntu runner. Its Bash steps default to the `application/` directory.

| Step | What it does |
| --- | --- |
| Check branch | A Bash `case` matches the target to the Git ref. For example, `production` requires `refs/heads/main`. PR verification skips this release-branch check |
| Checkout | Fetches full history and disables persistent Git checkout credentials. The history is available to the secret scan |
| Render the deployment Compose files | Runs `docker compose … --profile migration config --quiet` with placeholder values and disables implicit `.env` loading. Compose parses and merges the AWS files without starting services or pulling the release |
| Validate deployment code | ShellCheck checks the four application shell scripts. Ruff checks selected Python errors. `python3 -m unittest discover -s scripts -p 'test_*.py'` runs the deployment tests in `test_rollout.py` |
| Test backend | GitHub starts PostgreSQL 16 and Redis 7 service containers. A Python container installs test requirements and runs pytest against the dedicated `orderly_test` database and Redis DB 5. The nested `sh -ec` executes both commands and stops if the install fails |
| Test frontend | A Node 22 Alpine container runs `npm test` with the frontend mounted read-only |
| Build and check Nginx | Builds a backend image and a frontend image. The web build receives `VITE_APP_ENV` for the target environment or `preview` for a PR. The Nginx check starts a short-lived container with dummy API host mappings and runs `nginx -t` |
| Scan | Runs the installer and scanner Bash scripts described below. The security artifact uploads with `always()` and is kept for 30 days |
| Export | On a successful non-PR run, `docker save` packages the two images as `images.tar`. The step writes the tag and artifact name to `GITHUB_OUTPUT`. The image artifact is kept for one day |

The backend Dockerfile builds one Python image containing the API, worker, migration files, seed assets and secret loader. The frontend Dockerfile builds the Vite app under Node and copies the finished static files into Nginx. Each image is built once in this job. [Backend Dockerfile](application/backend/Dockerfile) · [Frontend Dockerfile](application/frontend/Dockerfile)

### Bash script `install-scanners.sh`

[application/scripts/install-scanners.sh](application/scripts/install-scanners.sh) takes the installation directory as its first argument. The workflow passes `$RUNNER_TEMP/scanners`.

1. `set -euo pipefail` stops on failures or missing variables and makes failed commands in a pipeline count as errors. `${1:?…}` requires the output directory.
2. `install_scanner` receives a tool name, a pinned download URL and the expected SHA-256. It uses `curl` with retries, checks the downloaded archive with `sha256sum -c`, extracts only the named binary and removes the archive.
3. The current pins are Gitleaks v8.30.1 and Trivy v0.77.0. The workflow prepends the temporary directory to `PATH` for the scan step.

### Bash script `scan.sh`

[application/scripts/scan.sh](application/scripts/scan.sh) creates the `reports/` directory and records failures in `status` so it can still finish later scans and leave artifacts for diagnosis.

| Scan | What the script records |
| --- | --- |
| `gitleaks git .. --redact` | Scans Git history starting at the repo root and writes redacted results to `gitleaks.json` |
| `trivy fs` | Checks application dependencies including development dependencies, skips the reports directory and writes `dependencies.json` |
| `trivy image` | Checks the backend and web images at the current `RELEASE_TAG`, then generates a CycloneDX SBOM for each |
| `jq -e` | Reads the three vulnerability reports. Any High or Critical finding with a nonempty `FixedVersion` makes the step fail. Unfixed findings stay in the reports |

The accumulated status also fails the job on secret findings or scanner and report-processing errors. A verify failure blocks publish.

### Publish the images that passed CI

The `publish` job downloads the image artifact and restores the exact builds with `docker load -i "$RUNNER_TEMP/images.tar"`. It uses the `publish-<environment>` GitHub Environment and the `AWS_PUBLISH_ROLE_ARN` role.

- [release_settings.py](application/scripts/release_settings.py) checks that the ECR hostname matches the configured AWS region and that the repository prefix ends in the selected environment. Its helpers verify that ECR returned the expected repository URI and that tags are immutable. They resolve a tag to an image digest in `sha256:…` form.
- The inline Bash uses `aws ecr get-login-password | docker login --username AWS --password-stdin …`. The shell expression `${ECR_REPOSITORY_PREFIX%%/*}` extracts the registry hostname. The login password is sent over stdin.
- [publish.py](application/scripts/publish.py) validates both destination repositories as it processes them. For each of `backend` and `web`, it retags the local image to the destination, pushes it and queries its digest. It writes the Release ID and both digests to the GitHub Summary only after both pushes succeed.

The shared release tag is `<git-sha>-<github-run-id>-<run-attempt>`. The tag identifies a pair of images in one environment. Deploy resolves both tags and uses the immutable digest references `repository@sha256:…` when it pulls. A partially published tag is unusable unless both images are present. A fresh CI run or rerun that includes verification produces a new attempt tag.

## 3. GitHub deployment and SSM

### Entry checks in `deploy.yml`

The workflow can receive a Release ID automatically after publish or through a manual dispatch.

1. `check-target` checks the branch and Release ID format before cloud access. Deploy requires a Release ID. Production rollback requires the exact previous Release ID. `seed` and `repair` take an empty Release ID. `initialize` is accepted only for deploy. Seed-only is available on dev and staging, and repair is available on staging and production.
2. The deployment job selects Environment `dev`, `staging` or `production`. It uses `concurrency.group: orderly-<environment>` with `cancel-in-progress: false`. Terraform plan and apply for the same environment use the same group.
3. Inline Bash compares the selected Git SHA with the current branch HEAD using `gh api`. For production it fetches the workflow approval history and uses `jq` to require an approval for Environment `production` from someone other than the workflow actor.
4. `configure-aws-credentials` exchanges the GitHub OIDC token for a temporary AWS STS session using `AWS_DEPLOY_ROLE_ARN`. The deployment job requests a 7,200-second role session. After a deploy failure, the failure step publishes the run URL and CloudWatch link to the SNS topic if AWS authentication succeeded.

### Bash script `send-release.sh`

[application/scripts/send-release.sh](application/scripts/send-release.sh) runs on the GitHub runner. It checks required variables before invoking the Python coordinator.

- `: "${VAR:?}"` uses the shell no-op command to enforce a value. All deployments require the region, ECR prefix, app-config secret ARN, ALB URL and log group.
- Dev additionally requires `EC2_INSTANCE_ID`. Staging and production require `ASG_NAME`, `TARGET_GROUP_ARN`, `ROLLOUT_ALARMS` and `DB_IDENTIFIER`. For those two environments it accepts an HTTPS ALB URL or HTTP with the AWS-provided ALB DNS format.
- Production checks that demo seed is disabled and requires `PRODUCTION_DRILL_EVIDENCE` for deploy. The Python coordinator checks that the evidence starts with HTTPS. Reviewing the drill contents is part of human approval.
- `exec python3 scripts/rollout.py` replaces the Bash process. The Python process owns the exit status seen by GitHub Actions.

### Python coordinator `rollout.py`

[application/scripts/rollout.py](application/scripts/rollout.py) decides what to deploy, where to deploy it, and when to move traffic.

| Functions | Responsibility |
| --- | --- |
| `check_alb_dns`, `smoke` | Check DNS and the public path. Smoke tests verify the web root, `/api/ready` and `/api/menu`. Transient gateway or DNS failures on GETs can be retried. Staging deploy additionally picks an active store and an available item, creates a guest order, checks it and cancels it. Order and cancellation POSTs are sent once per test |
| `build_from_tag` | Checks the tag format and fetches both ECR digests. Reads the two Compose files and all SQL migrations from the Git commit encoded in the tag. Hashes the Compose content and calculates per-file migration checksums |
| `deployed`, `verified` | Reads EC2 manifests through SSM, compares records across machines and cross-checks the environment, app-config ARN, tag, digests and Compose hash against Git and ECR |
| `choose` | For a new release, ensures existing migration files and checksums are preserved and pins the app-config version marked `AWSCURRENT`. For rollback, verifies the previous release and reuses its recorded app-config version. For production deploy, also requires the candidate commit to match the running workflow SHA |
| `command` | Reads the shell script from the runner checkout, sends it and the deployment manifest to one EC2 using `AWS-RunShellScript`, then polls for the result. CloudWatch receives command output |
| `members`, `targets`, `capacity` | Read ASG membership and ALB target status. The group must be stable, span at least two AZs and use EC2 health checks. The rollout enforces reserve capacity and checks that the other targets are healthy |
| `alarms`, `drain_initial_fleet`, `update` | Check CloudWatch alarms, remove targets from the ALB, wait for draining, apply the release and wait for healthy registration |
| `deploy`, `repair`, `execute` | Coordinate migration, roll traffic, perform final checks and update history, or restore empty replacement machines from the stable release |

In `command`, Python creates a base64-encoded JSON payload and shell-quotes the arguments with `shlex.join`. It runs the script through `bash /dev/fd/3 … 3<<'ORDERLY_SCRIPT' </dev/null`. Bash reads the script from file descriptor 3. Commands inside the script get an empty stdin and cannot accidentally read the rest of the script. The runner prints the SSM command ID. The SSM delivery timeout is 120 seconds, the remote execution limit is 900 seconds, and the runner polls up to 210 times at five-second intervals. An ambiguous send or timeout can leave the command running, so the coordinator stops with a reconciliation error and leaves the command ID for inspection.

### What SSM Parameter Store remembers

[release_history.py](application/scripts/release_history.py) reads and writes one Standard String parameter at `/orderly/<repository-prefix>/deployments`. The dev and staging states manage its creation and deletion. Production keeps the parameter outside Terraform state to retain rollback history across a full teardown. The runner initializes both records after the first verified deployment. It stores `stable` and `previous` together, with environment, release and deployment IDs, both ECR digests, the Compose hash and the app-config ARN and version. The script validates the relationship between the two records and enforces the parameter size. For older installations with no parameter it can use verified EC2 manifests as a starting point. A successful deploy or rollback promotes the records after verification. A redeploy of the same release and app-config version preserves the existing rollback slot. [Import an existing deployment parameter](terraform/terraform/DELIVERY.md#vòng-đời-parameter-lịch-sử-deploy)

Each EC2 also keeps a local manifest and both Compose files for its applied deployment. The runner uses Git for the actual Compose text and verifies it against the recorded hash. ECR holds release images. S3 serves Terraform state, media and bootstrap assets in this repo.

## 4. How Bash runs Docker Compose on EC2

[application/scripts/deploy-ec2.sh](application/scripts/deploy-ec2.sh) is the shell script executed by SSM on the target EC2. The positional arguments are AWS region, app environment, mode, log group and payload. The mode determines how much work it does.

| Mode | Effect on the EC2 |
| --- | --- |
| `current` | Reads `/opt/orderly/current/manifest.json`. Returns the identifying fields as JSON after checking that the symlink and deployment ID agree. Returns `null` if there is no current symlink |
| `previous` | Follows the current manifest's previous deployment ID to its local directory and checks the referenced manifest. Returns `null` if the previous local record is absent |
| `migrate` | Pulls backend and web images, then runs the one-off `migrate` service. The service command applies SQL migrations and runs the seed entry point |
| `seed` | Pulls the backend image and runs only `python -m orderly.seed` through the `migrate` service. On staging it passes the compatibility flag `--staging-menu`. It leaves the serving containers in place |
| `apply` | Saves the manifest and Compose files, pulls both images, recreates the serving stack, verifies readiness and records the new local deployment |
| `check` | Confirms that `current` points to the requested deployment, then probes the existing API and worker containers |

### Startup, lock and manifest

1. `set -euo pipefail` enables failure handling, `set +x` disables shell tracing, and `umask 077` restricts access to temporary files. The script exports the region and `APP_ENV`, validates the mode, and disables implicit Compose environment-file loading with `COMPOSE_DISABLE_ENV_FILE=1` and `unset COMPOSE_ENV_FILES`.
2. It creates `/opt/orderly/releases`, changes to `/opt/orderly` and acquires an exclusive lock via `exec 9>deploy.lock` and `flock -w 60 9`. This serializes operations on one EC2 even if two SSM commands arrive.
3. Read-only manifest modes return early. The other modes create a temporary working directory with an exit trap and use IMDSv2 to obtain the instance ID for the logs.
4. The script decodes the payload into `manifest.json`. An embedded Python block checks the environment, release ID, ECR digest syntax, Secrets Manager ARN and version, seed flag and deployment ID. It writes both Compose files and recomputes their combined hash. Bash exports the validated assignments line by line using `read -r`.
5. The host reads the pinned version of the app-config secret and extracts `APP_PORT`. It checks the region and port, with extra production checks for demo seed and cookie configuration. In `apply`, it saves the two Compose files and manifest under `/opt/orderly/releases/<run-id>-<attempt>/`. The migration and seed modes use the temporary directory.

### The actual Compose command

The script's `compose()` Bash function always uses the same project name and the deployment's two files.

```bash
docker compose -p orderly-aws \
  -f "$dir/docker-compose.ec2.yml" \
  -f "$dir/docker-compose.release.yml" "$@"
```

The project name remains `orderly-aws` across deployments, so Compose manages the same service names and project network as the files move between release directories. `"$@"` forwards arguments individually to Compose.

| File | What it contributes |
| --- | --- |
| [docker-compose.ec2.yml](application/docker-compose.ec2.yml) | Defines `api-a`, `api-b`, `worker`, `web` and `migrate`. Sets `APP_ENV`, `APP_VERSION`, the secret identifiers and S3 mode. Maps EC2 `APP_PORT` to Nginx container port `80`. Defines service commands and a 60-second worker stop grace period |
| [docker-compose.release.yml](application/docker-compose.release.yml) | Clears build configuration using `!reset`, pins images by digest and sets `pull_policy: never`. Clears backend service dependencies on migration so rollout can run migration explicitly. Assigns the migration profile to the one-off service and sets up the `awslogs` log driver |
| [docker-compose.yml](application/docker-compose.yml) | Defines the separate local setup, with local dependencies such as PostgreSQL, Redis and S3-compatible storage. The EC2 rollout uses the two AWS files above |

The start-up sequence in `apply` is as follows.

1. `compose --profile migration config --quiet` renders and validates the merged configuration.
2. The host uses its EC2 role to sign in to ECR with `docker --config "$scratch" login`. It pulls both pinned image references explicitly. The temporary Docker configuration is cleaned up with the scratch directory.
3. `compose stop -t 60 worker` gives the old worker time to handle shutdown. The next command starts or replaces the four long-running services.

```bash
compose up -d --no-build --pull never --force-recreate api-a api-b worker web
```

`-d` runs the containers in the background. `--no-build` and `--pull never` use the images already pulled on the host. `--force-recreate` recreates the service containers, which also refreshes their configuration and clears the old Nginx ready file.

The one-off migration step instead uses `compose run --rm --no-deps migrate`. `--rm` removes the temporary container afterward and `--no-deps` skips its service dependencies. For seed-only, the script overrides the migration service command with the seed program. The backend Dockerfile's entrypoint runs in both cases.

### How an EC2 becomes ready

1. The `ready()` function probes `api-a:8000`, `api-b:8000` and Nginx at `127.0.0.1` **from inside the web container**. Every `/api/ready` response must report `status=ok` and the expected `APP_VERSION`. The API readiness endpoint checks PostgreSQL and Redis.
2. It executes a direct menu query from inside the worker container to exercise the database schema without relying on Redis's cached menu. It also runs `orderly.worker probe` to verify that the running worker answers a Redis probe and its stream backlog is within the allowed age.
3. For `apply`, the shell retries readiness every three seconds within its 180-second deadline. On success it creates `/tmp/orderly-ready` in Nginx. Nginx returns 503 from `/alb-ready` until that file exists and then proxies the health check to the API.
4. The script creates `current.next` and uses `mv -Tf` to replace the `current` symlink. It keeps the three newest local deployment directories and attempts to remove older image references that those three no longer use. The runner separately checks the public ALB before marking the release stable.

The user-facing path is **browser → ALB listener → EC2 `APP_PORT` → Nginx on container port 80 → API on port 8000**. Terraform can configure HTTPS on listener 443 with a certificate. The target group uses HTTP to reach the EC2 port. The React bundle comes from Nginx. Nginx load-balances `/api/*` between both APIs and proxies AWS media requests to the backend, which uses the S3 bucket. RDS and ElastiCache run outside this Compose project. [Nginx config](application/frontend/nginx.conf) · [ALB configuration](terraform/terraform/modules/alb/main.tf)

## 5. What runs inside the containers

| Code | How it runs |
| --- | --- |
| [load_secrets.py](application/backend/load_secrets.py) | Backend image entrypoint. Reads the app-config secret using the pinned VersionId and validates allowed keys, region, seed and cookie settings. Reads the referenced database secret, places the PostgreSQL URL in `DATABASE_URL`, and then replaces itself with the service command via `os.execvp`. `docker compose exec` bypasses the entrypoint, so the readiness probes invoke the loader explicitly |
| [orderly.migrate](application/backend/orderly/migrate.py) | Runs before the serving containers are recreated. Takes a PostgreSQL advisory lock, creates or reads `schema_migrations` and applies each previously unapplied SQL file in filename order. Each file and its history row are committed together |
| [orderly.seed](application/backend/orderly/seed.py) | Runs after migration succeeds. Verifies `APP_ENV`, uses a transaction and seed lock, inserts missing data and refreshes menu caches. Dev and staging fill fixtures according to their environment. Production runs only admin initialization or versioned admin password update. Deleted seed accounts and closed demo stores are respected by the current seed code |
| [orderly.worker](application/backend/orderly/worker.py) | Reads order events from a Redis consumer group. Reclaims pending entries when a worker is replaced. Counts completed orders into daily sales, using the order row and a `counted` event to avoid double-counting. Handles `SIGTERM`, prints receipt log entries and responds to the EC2 readiness probe |
| Uvicorn and Nginx | Uvicorn serves the same FastAPI app in `api-a` and `api-b`. The `web` image serves the Vite build and routes to both APIs |

### Which system reads which secret?

- The **GitHub deployment runner** calls Secrets Manager metadata APIs to find the version labelled `AWSCURRENT`. It sends the ARN and VersionId in the manifest.
- The **EC2 host script** reads that version locally to extract the port and check runtime settings. The **backend entrypoint** reads the app-config values and the database credentials from EC2 using the instance role.
- The **seed process** reads the admin credential when creating the account or advancing its configured password version. Dev uses the same fixture passwords as local for customer and barista. Staging uses its configured demo secret for those roles. The runtime config can still carry a legacy reference during a transition, depending on the pinned version.

The app-config version is pinned to each deployment. The database-secret value is fetched at runtime without a VersionId by `load_secrets.py`. If Terraform changes the runtime configuration, a new deploy selects the new app-config version. A seed-only run or rollback uses the version recorded for the selected release. [Terraform app-config definition](terraform/terraform/dev/app-config.tf)

## 6. Dev, rolling deployment, rollback and repair

| Operation | What the coordinator does |
| --- | --- |
| Dev deploy | Reads current history, runs migration and seed on the one EC2, applies the release on that machine, and checks through the ALB. Recreating the only stack can briefly interrupt traffic |
| Staging or production deploy | Checks ASG membership, spare capacity, RDS point-in-time recovery availability and rollout alarms. Runs migration once on the first EC2, checks the old release against the migrated schema, then updates one EC2 at a time |
| First fleet deploy | Requires `initialize=true`, no healthy ALB target and no stable history. Runs migration, rechecks the empty fleet and drains any already-registered unready targets before bringing instances online |
| Rollback | Resolves and verifies the previous deployment, then applies its two digests, Compose files and app-config VersionId. Skips migration, seed and staging checkout. Applied database migrations and data remain in place |
| Seed-only | Verifies that the stable release is running, smoke-tests it and runs seed on one active EC2. Serves the same release afterward |
| Repair | Applies the verified stable release to empty replacement EC2s in the ASG. It can use Parameter Store when all EC2s were replaced. It skips migration and seed and keeps the stable and previous records |

For a normal rolling deployment, `update()` makes sure the remaining targets can serve, deregisters one target, waits up to 390 seconds for the target to leave the group, applies the release through SSM, registers the EC2 again and waits up to 240 seconds for it to become healthy. The coordinator checks the public ALB between updates. At the end it checks the release version, observes capacity and alarms for at least 120 seconds (180 by default), and checks each machine again. Staging's smoke test leaves a cancelled guest order for that deploy. Production uses read-only public checks and the internal worker probe.

If a deployment fails definitively during the update stage, the coordinator tries to restore changed nodes in reverse order using the old release. If initialization fails definitively, it can remove the nodes it just added. If the SSM result is ambiguous, recovery is incomplete, or the history write cannot be confirmed, it stops for reconciliation. For those cases the SSM command ID, local manifest, Parameter Store and ALB state show whether it is safe to retry.

### How CloudWatch affects deployment

- The Compose `awslogs` driver sends container logs to `LOG_GROUP` with a stream tag built from instance ID, release and container identity. The runner also configures SSM to send remote command output to that log group.
- Staging and production use the names in `ROLLOUT_ALARMS` as a gate. The Terraform defaults include minimum healthy-target count, target p95 latency above 0.5 seconds, and ALB plus target HTTP 5xx rate above 1%. The deployed thresholds may be overridden by Terraform variables. Every configured alarm must report `OK`. During initial staging or a rollback, the coordinator can wait up to five minutes for recovery while it checks the application.
- SNS is used for configured CloudWatch alarm actions and for workflow failure notification after AWS authentication succeeds. The `shared` stack's budget alert is independent of this monitoring and the app deployment. [Alarm definitions](terraform/terraform/dev/monitoring.tf) · [SNS and workflow variables](terraform/terraform/dev/delivery.tf)

## 7. How Terraform CI/CD supplies the infrastructure

[terraform.yml](.github/workflows/terraform.yml) validates infrastructure code. On an authorized manual run it can create a plan or apply reviewed infrastructure changes. The application workflow consumes resources that already exist.

### Validation and infrastructure jobs

1. The `validate` job runs on relevant PRs and pushes, and precedes every manual plan/apply. Its dispatch check matches `dev` and `staging` to the same-named branches and `production` and `shared` to `main`. An apply dispatch requires a 64-character SHA-256.
2. It installs Terraform 1.16.0, checks formatting and uses `bash -n` and ShellCheck on `scripts/ci-terraform`. `make validate-all` initializes and validates all roots and modules with `-backend=false`, using a runner-local provider cache. `make test` covers the VPC, bootstrap and application roles offline. These validation steps run without assuming the AWS Terraform role.
3. The `infrastructure` job runs for manual dispatch after validation. It uses GitHub Environment `terraform-<target>`, checks `AWS_REGION`, `TF_STATE_BUCKET` and the Terraform role, and runs `make prepare-docker` for application targets. It then assumes `AWS_TERRAFORM_ROLE_ARN` using GitHub OIDC and runs the Terraform Bash driver.

### Bash script `ci-terraform`

[terraform/terraform/scripts/ci-terraform](terraform/terraform/scripts/ci-terraform) runs from the Terraform project directory on the GitHub runner.

1. Sources `common.sh`, selects the target root and S3 state key, and rechecks the GitHub Actions branch, operation, bucket and region. It keeps plan files private with `umask 077` and removes the temporary saved plan on exit.
2. For `shared`, unsets the database and admin password inputs and stops if the budget email is still the template address. For app environments it requires `TF_DB_PASSWORD` and `TF_ADMIN_PASSWORD` supplied as `TF_VAR_*` values. Dev uses the repo's `dev.tfvars`. Staging and production write the environment's `ENV_TFVARS` into a private runner file and reject obsolete S3 release variables.
3. Runs `terraform init` with the target state bucket, region and key. Then it runs `terraform plan` with a five-minute lock timeout and `-detailed-exitcode`. Exit code 0 records no changes, 2 means a plan with changes, and other exit codes fail the job.
4. Runs `terraform show -json` through [plan-digest.py](terraform/terraform/scripts/plan-digest.py). The helper rejects plans that are errored, deferred or inapplicable and hashes a sorted representation of the reviewable content and target context. The context includes the commit, target, state bucket and key, region and role. The helper omits `db_password` from the variables it hashes. The Summary records the SHA-256 used for confirmation.
5. For `apply`, the script generates its own plan, checks that its digest matches the reviewed one and verifies that the branch still points to the same commit. It applies that saved plan. A new change to the infrastructure plan requires a fresh review.

### Bash scripts behind the local Terraform Makefile

These scripts explain how the AWS resources and identities can be prepared outside GitHub Actions. The automated infrastructure job uses `ci-terraform` as its entry point.

| Script | Purpose and behavior |
| --- | --- |
| [common.sh](terraform/terraform/scripts/common.sh) | Resolves paths relative to the Terraform project. `select_env` sets the default workspace and `<env>/terraform.tfstate`. Staging and production reuse the `dev/` Terraform root with isolated local Terraform data and plan paths. `require_backend` verifies that the local backend settings exist. `load_secret_var_args` adds the env-specific local secret var file only for the three app environments |
| [bootstrap-state](terraform/terraform/scripts/bootstrap-state) | Initializes and applies the local bootstrap root using `env/bootstrap.tfvars`. It manages the state bucket, GitHub OIDC provider and Terraform CI roles, then writes the bucket and region to `env/backend.hcl` through a temporary file |
| [init](terraform/terraform/scripts/init) | Sources the helpers and initializes the selected Terraform root with `env/backend.hcl` and its own S3 backend key. Passes additional init arguments through |
| [plan](terraform/terraform/scripts/plan) | Removes any stale plan, loads the target tfvars and local secret var file as applicable, and saves a new plan using the selected environment's state settings |
| [apply](terraform/terraform/scripts/apply) | Requires a saved plan, displays it with `terraform show` and waits for the operator to type `yes`. Applies that plan with the applicable secret inputs. Removes the plan after success |
| [output](terraform/terraform/scripts/output) | Prints Terraform outputs. For staging it additionally queries the current ASG and prints generated Session Manager command examples for `InService` EC2s |
| [destroy](terraform/terraform/scripts/destroy) | Selects the target state, checks for misplaced bootstrap or legacy release resources, removes the local saved plan and invokes Terraform destroy for that target |

### How a fresh EC2 gets Docker and Compose

1. [prepare-docker-plugins.py](terraform/terraform/scripts/prepare-docker-plugins.py) reads the pinned Compose and Buildx URLs and SHA-256 values from [docker-plugins.json](terraform/terraform/dev/docker-plugins.json). It reuses valid binaries in `env/.docker-plugins`, downloads into a temporary directory when needed, verifies the hash and moves the verified result into place.
2. When `ec2.install_docker` is enabled, [docker.tf](terraform/terraform/dev/docker.tf) checks the local binary hashes, uploads the files to S3 under keys that include their checksums, and renders a user-data script with their locations. The dev instance and the ASG launch template both receive this rendered bootstrap as applicable.
3. [docker.sh.tftpl](terraform/terraform/dev/user-data/docker.sh.tftpl) is Bash executed on EC2. It checks Amazon Linux 2023 and x86_64, retries installing Docker and AWS CLI with `dnf`, then downloads Compose and Buildx from S3. It checks both hashes again before installing the binaries under `/usr/local/lib/docker/cli-plugins`. It creates the Compose symlink, sets up the `ssm-user` account when necessary, adds the two configured users to the Docker group, starts Docker and runs the two version checks.
4. For the single dev EC2, Terraform also defines an SSM bootstrap association when Docker bootstrap is enabled. The inline Bash waits for cloud-init, checks the Docker service, group membership and plugin checksums, and runs the same installer only when those checks fail. Bootstrap prepares the machine. An application deploy through SSM populates its Orderly containers.

In `application/scripts/`, [test_rollout.py](application/scripts/test_rollout.py) is the CI test suite for release selection, AWS interactions, smoke tests and failure handling. [gen_menu_art.py](application/scripts/gen_menu_art.py) generates demo menu artwork and sits outside the application deployment sequence. The deployed seed program uses the existing image assets packaged by the backend Dockerfile.

## 8. OIDC, GitHub settings and failure diagnosis

### Who receives AWS permissions

| Identity | Used for |
| --- | --- |
| GitHub publish role | ECR login, pushing the two image repositories and resolving image digests |
| GitHub deploy role | Reading release metadata, sending SSM commands, managing deployment history, checking the ASG, ALB, RDS and alarms where configured, and sending failure notifications |
| EC2 instance role | SSM Agent access, pulling from ECR, reading runtime secrets and permitted S3 objects, using KMS as configured and writing CloudWatch logs |
| GitHub Terraform role | The infrastructure operation and access to its state key |

GitHub OIDC tokens are exchanged with AWS STS by `configure-aws-credentials`. [Bootstrap](terraform/terraform/shared/bootstrap-state/) owns the account-level IAM provider, Terraform CI roles and state bucket. Each environment owns its application roles and removes them when destroyed. Each app environment has distinct role trust policies for publish and deploy. They match the GitHub Environment subject, repository and branch constraints and the `sts.amazonaws.com` audience. AWS IAM needs one GitHub provider per AWS account using these roles. The optional budget stack is managed separately. [Role definitions](terraform/terraform/dev/github-actions.tf) · [Infrastructure setup](terraform/terraform/DELIVERY.md)

| Where to set values in GitHub | Values used by the workflows |
| --- | --- |
| `publish-<env>` Environment variables | `AWS_PUBLISH_ROLE_ARN`, `AWS_REGION`, `ECR_REPOSITORY_PREFIX` |
| `<env>` Environment variables | `AWS_DEPLOY_ROLE_ARN`, `AWS_REGION`, `ECR_REPOSITORY_PREFIX`, `APP_CONFIG_SECRET_ID`, `ALB_URL`, `LOG_GROUP`, `ALERT_TOPIC_ARN` |
| `dev` Environment variables | `EC2_INSTANCE_ID` |
| `staging` and `production` Environment variables | `ASG_NAME`, `TARGET_GROUP_ARN`, `DB_IDENTIFIER`, `ROLLOUT_ALARMS`, `MIN_SERVING_TARGETS` and optional `OBSERVE_SECONDS` |
| `production` Environment configuration | Independent reviewer approval and a `PRODUCTION_DRILL_EVIDENCE` URL for deploy |
| `terraform-<env>` Environment variables | `AWS_TERRAFORM_ROLE_ARN`, `AWS_REGION`, `TF_STATE_BUCKET` and `ENV_TFVARS` for staging or production |
| App Terraform Environment secrets | `TF_DB_PASSWORD` and `TF_ADMIN_PASSWORD` |

Terraform exports the two app variable maps as `github_publish_variables` and `github_deploy_variables`. The repository's deployment runbook has the branch protection and initial setup details. [Deployment runbook](.github/DEPLOYMENT.md)

### Where to look when a run fails

| Symptom | First place to check |
| --- | --- |
| Verification fails before publish | Open the failed step and, for a scan failure, the `security-<attempt>` artifact. A Compose render error happens before any EC2 command |
| `docker load` succeeds but OIDC fails | Check the IAM OIDC provider in the account named by the role, the job's `publish-<env>` or `<env>` Environment, and the role trust subject, audience and branch. At this point the runner has loaded the image tar but has not obtained AWS credentials |
| ECR refuses a release tag or deploy says an image is missing | Compare both ECR repositories with the exact Release ID from the publish Summary. Check that the job targeted the right Environment and that the tag exists in both repositories |
| SSM command fails or remains uncertain | Open Systems Manager Run Command with the printed command ID. Use its instance output and `LOG_GROUP` to locate the failure. If the outcome is uncertain, verify whether the original command is still active and compare EC2 manifests, ALB status and Parameter Store |
| EC2 fails readiness | Check whether each API returns the expected version, whether RDS and Redis are reachable with the pinned configuration, and whether the direct menu query or worker probe fails. At the ALB, check target health and the `/alb-ready` path |
| Deployment succeeds on EC2 but fails public smoke or alarm checks | Compare `ALB_URL`, DNS, target health and the CloudWatch alarms named in the run. In staging, also check the presence of an active store and an available menu item |
| Rollback target missing | Look at the `previous` deployment in Parameter Store and the last successful Summary. Check that both image digests, the Git commit and the pinned app-config version remain available |

For a concrete dev run, follow **Verify → Publish → Deploy Orderly** in GitHub. The publish Summary identifies the release and digests. The deployment log maps each remote mode to an SSM command ID. The EC2's `current` manifest shows what that machine applied. Parameter Store records the release that passed final checks. Those four records let you trace the same release from the built images to the public ALB.
