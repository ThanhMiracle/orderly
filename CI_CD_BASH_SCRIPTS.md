# Orderly CI/CD shell scripts

Orderly uses Bash on the GitHub Actions runner to validate the code, build and publish images, and run Terraform. During deployment, the runner uses AWS Systems Manager (SSM) to execute a separate Bash script on EC2. That script starts the release with Docker Compose. This walkthrough follows the current workflow files and shows where each command runs, what it reads, and what makes it fail.

## 1. How a run starts

| Trigger | What runs |
| --- | --- |
| Pull request | The reusable application workflow verifies, builds, and scans. It can upload scan reports. |
| Push to `dev` | Verify, publish the images to dev ECR, then deploy to the dev EC2 instance. |
| Push to `staging` or `main` | Verify and publish to staging or production ECR respectively. Manual release runs can also request deployment. |
| Manual **Deploy Orderly** | Run `deploy`, `rollback`, `seed`, or `repair` under the selected environment’s rules. |
| Terraform workflow | Matching PRs and pushes validate Terraform. A manual dispatch can also run an environment-specific `plan` or `apply`. |

`dev.yml`, `staging.yml`, and `production.yml` pass inputs to `orderly.yml`. Their jobs use `uses:` to call the reusable workflow. Within a job, GitHub executes `run:` blocks as shell commands. The application and Terraform workflows explicitly select Bash, which GitHub runs with `-e` and `pipefail`. The deploy workflow explicitly selects Bash for its approval check and uses the Linux default shell for its other `run:` blocks. The standalone scripts set their own `set -euo pipefail`. This stops execution on many unhandled failures, treats unset variables as errors, and makes a pipeline fail when one of its commands fails. Scripts can handle expected failures using `if`, `until`, or `||`. [Environment callers](.github/workflows/dev.yml) · [Staging](.github/workflows/staging.yml) · [Production](.github/workflows/production.yml) · [GitHub shell syntax](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)

## 2. Application verification and publishing

The shell steps in `orderly.yml` normally start in `application/`. The `verify` job supplies PostgreSQL 16 and Redis 7 as test services with health checks. `RELEASE_TAG` is `<git-sha>-<run-id>-<run-attempt>`, so a full rerun gets a different tag. [Reusable workflow](.github/workflows/orderly.yml)

### All nine `run:` blocks in `orderly.yml`

| Job and step | What the shell does |
| --- | --- |
| `verify` · Check release branch | A Bash `case` matches `TARGET:GITHUB_REF` against `dev:refs/heads/dev`, `staging:refs/heads/staging`, or `production:refs/heads/main`. The default branch prints a GitHub error annotation and exits `1`. PR runs skip this gate. |
| `verify` · Validate scripts and rendered Compose | `docker compose … --profile migration config --quiet` renders the base EC2 Compose file and release overlay with dummy inputs. `COMPOSE_DISABLE_ENV_FILE=1` keeps implicit `.env` values out. `shellcheck scripts/*.sh` analyzes the four checked-in application shell scripts. The runner installs pinned Boto3 and Ruff, checks selected Python error classes, and uses `unittest discover` to run the orchestration tests. |
| `verify` · Test the backend | `docker run --rm --network host` starts `python:3.12-slim` with the backend mounted read-only at `/app`. Its test database and Redis URLs point to the runner’s service ports, using PostgreSQL database `orderly_test` and Redis database `5`. The container runs `sh -ec` to install dev dependencies and run Pytest without the cache provider. `-c` consumes the command string and `-e` stops if dependency installation fails. |
| `verify` · Test frontend | A temporary `node:22-alpine` container mounts the frontend read-only and runs `npm test`, which invokes `node --test`. |
| `verify` · Build once and check Nginx | Two `docker build --pull` commands build the backend and web images under the same release tag. `docker run … nginx -t` tests the built web image’s Nginx configuration. Temporary `api-a` and `api-b` hostname entries let Nginx resolve its configured upstreams during that test. |
| `verify` · Scan history, dependencies and images | Runs `install-scanners.sh` into `$RUNNER_TEMP/scanners`, then prepends that directory to `PATH` for `scan.sh`. Either script can fail the verification step. |
| `verify` · Export verified images | On a successful branch run, `docker save` writes both images to one `images.tar`. `echo … >> "$GITHUB_OUTPUT"` sets the release tag and artifact name for the publish job. PR runs skip export. |
| `publish` · Load images and install Boto3 | After the download action retrieves the tarball, `docker load` restores the verified images on the publish runner. The step installs Boto3 for ECR operations. |
| `publish` · Validate destination, log in, and push | After the OIDC credentials action assumes the publisher role, `release_settings.py` checks the destination. `aws ecr get-login-password` feeds Docker via `--password-stdin`. `${ECR_REPOSITORY_PREFIX%%/*}` removes the repository path from the prefix, leaving the registry hostname for `docker login`. `publish.py` checks each repository is immutable, tags and pushes each loaded image, reads the ECR digests, and prints both digest references after both pushes succeed. |

The artifact actions upload any available scan reports for 30 days even if verification fails. The image tarball is retained for one day. Publishing uses the `publish-<target>` GitHub Environment and never runs on a PR. The optional deployment job calls `deploy.yml` only after verification and publishing succeed and deployment was requested. If a push fails after publishing one image, that release ID can be incomplete. The deploy resolver requires both images under the same ID. [Workflow](.github/workflows/orderly.yml) · [Frontend test command](application/frontend/package.json) · [Destination checks](application/scripts/release_settings.py) · [Publisher](application/scripts/publish.py)

Both `docker build` calls also run shell-form `RUN` instructions. The backend build updates Debian packages, installs the Python dependencies, and creates the non-root `appuser`. The frontend build runs `npm ci` and the Vite build in its Node stage, then updates Alpine runtime packages in the Nginx image and copies in the compiled site. [Backend Dockerfile](application/backend/Dockerfile) · [Frontend Dockerfile](application/frontend/Dockerfile)

### `application/scripts/install-scanners.sh`

1. `${1:?…}` requires a nonempty installation directory. `mkdir -p` creates it if needed.
2. `install_scanner` takes a binary name, a release archive URL, and the expected SHA-256. `curl -fsSL` follows redirects, fails on HTTP errors, suppresses progress, and still shows errors. The retry options retry download errors up to three times after the initial attempt.
3. `sha256sum -c -` reads the expected checksum and archive path from standard input and verifies the downloaded file. The following `tar` extracts just the named executable into the destination. On success, the script removes the downloaded archive.
4. The function runs for Gitleaks `8.30.1` and Trivy `0.77.0`. A failed download, checksum, or extraction stops the step. A checksum failure prevents extraction of that archive. [Script](application/scripts/install-scanners.sh)

### `application/scripts/scan.sh`

1. Creates `reports/` and initializes a shared `status=0`. Each `|| status=1` records failure and lets the remaining checks run, so CI can still collect available reports.
2. `gitleaks git ..` scans the parent Git repository from the `application/` directory. It redacts findings and writes `reports/gitleaks.json`. The full checkout in `verify` supplies Git history for the scan.
3. `trivy fs` scans the application directory for dependency vulnerabilities, includes dev dependencies, skips `reports/`, and writes `reports/dependencies.json`. The shared options limit the vulnerability reports to `HIGH` and `CRITICAL` severity.
4. A loop scans `orderly-backend:$RELEASE_TAG` and `orderly-web:$RELEASE_TAG`. For each image it writes a vulnerability report (`backend.json` or `web.json`) and a separate CycloneDX software bill of materials (`backend.cdx.json` or `web.cdx.json`).
5. `jq -e` reads the three vulnerability reports and checks for findings with a nonempty `FixedVersion`. It prints the package, vulnerability ID, and fixed version for those findings, then returns failure. Unfixed findings remain in the reports. The script’s final `exit "$status"` blocks export if Gitleaks reported a secret, a check failed, or a high or critical vulnerability has a fix. [Script](application/scripts/scan.sh)

## 3. Application deployment on the GitHub runner

### All four `run:` blocks in `deploy.yml`

1. **Check deployment branch.** Maps the target to its allowed Git ref. A release ID is compulsory for `deploy` and production `rollback`. Any supplied ID must match the 40-character lowercase Git SHA plus run ID and attempt format. `initialize` is valid only for `deploy`. `seed` and `repair` require an empty release field. `repair` is fleet-only and `seed` is restricted to dev and staging.
2. **Verify branch and independent production approval.** `gh api` requests the current branch SHA and the Bash comparison checks it against `GITHUB_SHA`. In production, `gh api` also reads approvals for the current run. The `jq -e` predicate requires an approved `production` Environment entry from someone other than `GITHUB_ACTOR`. Boto3 is installed after these checks, before the OIDC action assumes the deployment role.
3. **Run the operation.** The workflow changes to `application/` and runs `bash scripts/send-release.sh`. It passes inputs and environment variables for the target, ECR, SSM, the app-config secret, and the ALB through the job environment. GitHub’s `orderly-<target>` concurrency group also coordinates with Terraform for that target.
4. **Notify operations.** If the job fails after the AWS credentials step succeeds, `aws sns publish` sends the GitHub run URL and a CloudWatch alarms link to `ALERT_TOPIC_ARN`. A failure before credentials are acquired skips this notification step. [Deployment workflow](.github/workflows/deploy.yml)

### `application/scripts/send-release.sh`

This is the Bash entrypoint on the runner. `:` is a no-op command. Its arguments such as `${AWS_REGION:?}` force Bash to check that the named variables are present and nonempty.

| Environment | Checks before the Python handoff |
| --- | --- |
| All targets | Requires `AWS_REGION`, `ECR_REPOSITORY_PREFIX`, `APP_CONFIG_SECRET_ID`, `ALB_URL`, `LOG_GROUP`, and a recognized `APP_ENV`. |
| Dev | Requires `EC2_INSTANCE_ID` for its single-host deployment. |
| Staging and production | Requires `ASG_NAME`, `TARGET_GROUP_ARN`, `ROLLOUT_ALARMS`, and `DB_IDENTIFIER`. The shell accepts an HTTPS ALB URL or an HTTP URL matching the AWS ALB DNS pattern. |
| Production | Requires `SEED_DEMO_DATA=false` (defaulting to `false` when unset or empty). A new deploy also requires `PRODUCTION_DRILL_EVIDENCE`. The Python coordinator checks the evidence URL starts with `https://`. |

`exec python3 scripts/rollout.py` replaces the Bash process with Python. The Python process’s exit status becomes the shell step’s result. The coordinator resolves ECR digests, reads Compose and migration files from the release commit, selects the pinned app-config version, and decides which SSM modes to run. [Bash entrypoint](application/scripts/send-release.sh) · [Python coordinator](application/scripts/rollout.py)

### The shell bridge inside `rollout.py`

`command()` reads the checked-in `deploy-ec2.sh`, puts it into a quoted heredoc, and uses SSM’s `AWS-RunShellScript` document to execute it on one target instance. This abridged command shows the file descriptor used for the script and the five positional arguments.

```bash
bash /dev/fd/3 "$region" "$environment" "$mode" "$log_group" "$payload" \
  3<<'ORDERLY_SCRIPT' </dev/null
# Contents of deploy-ec2.sh go here.
ORDERLY_SCRIPT
```

- File descriptor `3` supplies the Bash script. Standard input is `/dev/null`, so Docker Compose can’t consume the script text from standard input. `shlex.join` in Python quotes the real argument values.
- The payload is a base64-encoded JSON deployment manifest with release metadata and Compose file contents. The `current` and `previous` calls send `-` because they read host state. Database credentials are fetched on EC2. [Secrets Manager walkthrough](DOCKER_COMPOSE_SECRETS.md)
- The runner sets a 120-second SSM delivery timeout and a 900-second command execution timeout. It can poll 210 times at five-second intervals, logs the SSM command ID, and sends command output to CloudWatch. Success requires SSM status `Success` and response code `0`. A confirmed `Failed` result is handled as an error. An ambiguous send or poll result, cancellation, or timeout requires reconciliation before another command is sent. [Coordinator](application/scripts/rollout.py) · [AWS SSM Run Command](https://docs.aws.amazon.com/systems-manager/latest/userguide/run-command.html)

## 4. `application/scripts/deploy-ec2.sh` on EC2

This Bash script runs as root through SSM. Its arguments are the AWS Region, Orderly environment, EC2 mode, CloudWatch log group, and manifest payload. These host modes are used by the runner’s higher-level deployment operations. [Host script](application/scripts/deploy-ec2.sh)

| EC2 mode | What happens on the host |
| --- | --- |
| `current` | Reads `/opt/orderly/current/manifest.json`, verifies the symlink agrees with its deployment ID, and returns selected metadata or JSON `null`. |
| `previous` | Uses the current manifest’s `previous` field to find the earlier local manifest and returns its metadata or `null` if unavailable. |
| `migrate` | Builds temporary Compose configuration, pulls the pinned images, and runs the one-off migration service. Its `sh -ec` runs `python -m orderly.migrate` followed by `python -m orderly.seed` only if migration succeeds. |
| `seed` | Pulls the stable backend digest and runs only `python -m orderly.seed` through the migration service. Staging passes `--staging-menu` for compatibility with older images. Production rejects this mode. |
| `apply` | Saves the candidate manifest and Compose files, pulls both digests, recreates the long-running services, and updates the host’s `current` link after readiness passes. |
| `check` | Verifies the `current` link points at the expected release directory and runs the same local readiness probes without recreating containers. |

### Startup, locking, and manifest validation

1. `set +x` turns off command tracing. `umask 077` restricts permissions on new files. The script validates the environment and mode, sets `COMPOSE_DISABLE_ENV_FILE=1`, and unsets `COMPOSE_ENV_FILES` so the deployment uses the validated inputs supplied by the script.
2. Creates `/opt/orderly/releases` with mode `700` and opens `deploy.lock` on file descriptor `9`. `flock -w 60 9` gives a competing local command up to a minute to release the lock. `current` and `previous` read manifests under this lock and exit before preparing a candidate release.
3. For the other modes, `mktemp -d` creates a scratch directory and the `EXIT` trap removes it. The script gets an IMDSv2 token and uses it to read the EC2 instance ID for log naming.
4. Bash decodes the payload to `manifest.json`. Embedded Python validates the environment, release and deployment IDs, both ECR digest references, the configuration secret ARN and version, and the seed flag. It writes the two Compose files to the scratch directory and verifies their combined SHA-256 matches `compose_revision`. Bash reads the resulting validated `NAME=value` lines and exports them as arguments to `export`, without evaluating them as shell code.

### Compose inputs, ECR, and container startup

5. The host calls `aws secretsmanager get-secret-value` with the pinned config version and pipes the JSON into Python. The Python block checks the configured region, production demo-seed and cookie settings, and the port range `1–65535`. The pipeline emits only `APP_PORT` into the shell variable. Failure here exits `78`. Backend containers receive the secret ARN and version and obtain their own settings in the Python entrypoint. [Secrets Manager walkthrough](DOCKER_COMPOSE_SECRETS.md)
6. The `compose()` function always selects `-p orderly-aws` and the same two files. `apply` copies them and the manifest to `releases/<deployment-id>/`. `seed` and `migrate` use the scratch copies. The release overlay selects immutable image digests, removes build directives and automatic backend migration dependencies, adds the `migration` profile, and sends service logs to CloudWatch through `awslogs`. [Base Compose file](application/docker-compose.ec2.yml) · [Release overlay](application/docker-compose.release.yml)
7. Mutating modes render Compose quietly before Docker pulls images. The script sends the ECR password over standard input and uses `docker --config "$scratch"` for login and pulls, so the registry credentials are kept in the temporary Docker configuration. It always pulls the pinned backend digest. `seed` runs and exits at this point. The other mutating modes also pull the web digest. `migrate` runs its one-off task and exits after the pull. Both one-off commands use `compose run --rm --no-deps` to remove the task container on exit and skip starting dependent services.
8. `apply` stops the worker with a 60-second grace period. `docker compose up -d --no-build --pull never --force-recreate api-a api-b worker web` then starts the exact images already pulled for the candidate release. The migration service runs separately under the coordinator. A dev deployment can briefly interrupt traffic while its single instance switches containers.

### Readiness, activation, and cleanup

9. `ready()` starts from the `web` container and uses `wget` with a five-second timeout to query `/api/ready` on `api-a:8000`, `api-b:8000`, and the local Nginx proxy. The Python check requires JSON `status=ok` and the expected `APP_VERSION` from every endpoint.
10. Two `docker compose exec -T worker` commands explicitly invoke `load_secrets.py`, since `docker exec` bypasses the image entrypoint. The first opens a PostgreSQL connection and calls `_load_menu` directly to verify schema compatibility without relying on Redis’s cached menu. The second runs `orderly.worker probe`, which waits for the worker to acknowledge a Redis probe and checks the age of the oldest pending or queued order. Its default maximum age is 120 seconds. The `-T` flag disables the terminal for these noninteractive commands. [Worker probe](application/backend/orderly/worker.py)
11. `apply` retries readiness with three-second sleeps and a 180-second deadline checked after failed probes. After success it creates `/tmp/orderly-ready` inside `web`, which Nginx checks at `/alb-ready`. It creates `current.next` and renames it over `current` to switch the host’s manifest pointer. [Nginx readiness route](application/frontend/nginx.conf)
12. A final Python block keeps the three newest release directories by modification time. It attempts to remove image references used exclusively by older directories and removes those directories. A Docker image removal failure is tolerated. The scratch directory is removed by the exit trap. [Host script](application/scripts/deploy-ec2.sh)

### How the runner uses these modes

| Workflow operation | Host calls and rollout behavior |
| --- | --- |
| `deploy` | Reads the current deployment, chooses a candidate, runs `migrate` once on the first node, then runs `apply` on each node. For an existing fleet it checks the old code against the migrated schema first. Staging and production drain and restore one ALB target at a time during a normal rollout. Dev uses one host. |
| `rollback` | Finds the previous verified release in Parameter Store or local manifests, then runs `apply` with those image digests and the original app-config version. It skips `migrate` and `seed`, so existing database schema changes stay in place. |
| `seed` | Smoke-tests the running stable release and calls `seed` on an active dev or staging node. |
| `repair` | Checks active fleet nodes and applies the stable release to empty replacement nodes, skipping migration and seed. It can recover the stable record from Parameter Store when local manifests are unavailable. |

The runner checks ALB readiness and the expected public version before promoting a release in Parameter Store. When switching a fleet target, it allows up to 390 seconds for draining and up to 240 seconds for the target to become healthy again. It also checks target health and CloudWatch alarms during the observation window, which defaults to 180 seconds with a minimum of 120 seconds. A new staging deploy checks the checkout flow by creating and canceling a test guest order. For a confirmed rollout failure, Python attempts to restore changed hosts in reverse order if a stable release exists. A host’s `current` link records its local readiness milestone. The Parameter Store `stable` record marks deployment-wide success. [Coordinator](application/scripts/rollout.py) · [Release history](application/scripts/release_history.py)

## 5. Terraform CI and infrastructure changes

`terraform.yml` runs Bash in `terraform/terraform` with `TF_IN_AUTOMATION=true`, `TF_INPUT=0`, and the Terraform version pinned in the workflow. PRs and pushes matching the Terraform paths run validation. The infrastructure job requires a manual `plan` or `apply` dispatch after validation succeeds. [Terraform workflow](.github/workflows/terraform.yml)

### All seven `run:` blocks in `terraform.yml`

| Job and step | What the shell does |
| --- | --- |
| `validate` · Check manual dispatch | Maps `shared` and `production` to `main` and the other targets to their same-named branches. It accepts `plan` or `apply` and requires a lowercase 64-character plan digest for `apply`. |
| `validate` · Check formatting and scripts | `make fmt-check` runs `terraform fmt -check -recursive`. `bash -n` parses `ci-terraform` without executing it. `shellcheck -x` also follows the sourced `common.sh`. |
| `validate` · Validate all roots and modules | Creates a temporary provider cache and sets `TF_PLUGIN_CACHE_DIR` for `make validate-all`. A Bash loop in the Makefile visits `dev`, `shared`, `oidc`, `shared/bootstrap-state`, and each module directory. It runs `terraform init -backend=false` and `terraform validate`, using the read-only lockfile for the roots. |
| `validate` · Test VPC with a mock AWS provider | `make test` initializes `modules/vpc` with the backend disabled and runs `terraform test` using the module’s mocked provider configuration. |
| `infrastructure` · Check Terraform settings | Uses `: "${VAR:?message}"` to require `AWS_REGION`, `TF_STATE_BUCKET`, and `TF_ROLE_ARN` from the `terraform-<target>` environment. |
| `infrastructure` · Verify Docker plugins for EC2 | On targets other than `shared`, `make prepare-docker` runs `prepare-docker-plugins.py`. The helper reads the pinned Compose and Buildx URLs and checksums, reuses matching cached files, and verifies new downloads before moving them into `env/.docker-plugins`. |
| `infrastructure` · Plan and check approval before applying | After the OIDC credentials action, calls `bash scripts/ci-terraform` with the dispatch digest, target settings, and database and admin passwords supplied as `TF_VAR_*` variables where required. |

[Workflow](.github/workflows/terraform.yml) · [Makefile](terraform/terraform/Makefile) · [VPC tests](terraform/terraform/modules/vpc/tests/vpc.tftest.hcl) · [Plugin download helper](terraform/terraform/scripts/prepare-docker-plugins.py)

### `terraform/terraform/scripts/common.sh`

- `source scripts/common.sh` executes the helper in the current Bash process, so its variables and functions are available to `ci-terraform`. `BASH_SOURCE[0]` locates `common.sh` itself, allowing `ROOT_DIR` to point at the Terraform directory.
- `select_env` validates the target, sets the default Terraform workspace, and uses `<target>/terraform.tfstate` as the S3 state key. Staging and production use the `dev/` Terraform root with separate `TF_DATA_DIR` paths under `dev/.terraform/<target>/`. Dev, staging, and production get `-var=state_environment=<target>` to match their state. The separate `oidc` root uses the local Makefile commands to manage the account-wide GitHub provider.
- `require_backend` and `load_secret_var_args` are for the local wrappers. They check `env/backend.hcl`, public tfvars, and the private `.tfvars.secret` file where required. CI supplies the backend settings and passwords through the GitHub Environment. [Shared Bash helper](terraform/terraform/scripts/common.sh)

### `terraform/terraform/scripts/ci-terraform`

1. **Validate the runner and target.** Uses strict mode and `umask 077`, sources `common.sh`, and calls `select_env`. Requires `GITHUB_ACTIONS=true`, the correct branch, operation `plan` or `apply`, and valid-looking backend bucket and Region values.
2. **Select the variable source.** Dev uses the checked-in `env/dev.tfvars`. Staging and production write `ENV_TFVARS` to a private file in `$RUNNER_TEMP` and reject legacy release-storage keys. The three app environments require both password variables. Shared uses `env/shared.tfvars`, unsets the app password inputs, and fails if the example budget email is still set.
3. **Initialize the real remote backend.** Calls `terraform init` in the selected root with the bucket, region, and environment-specific state key. Uses `-lockfile=readonly` and disables prompts. The `EXIT` trap removes the temporary binary plan if one exists.
4. **Generate a fresh plan.** `terraform plan` saves a binary plan, waits up to five minutes for the state lock, and uses `-detailed-exitcode`. `|| result=$?` captures the status for the next `case`. `0` means no changes and exits successfully. `2` means there are changes and the run continues. Other statuses fail the step. [Terraform plan exit codes](https://developer.hashicorp.com/terraform/cli/commands/plan#detailed-exitcode)
5. **Generate a review digest.** `terraform show -json` pipes the plan into `plan-digest.py`. It checks that the plan can apply and has no errors or deferred changes. The digest covers the commit, target, backend identifiers, role, selected variables, outputs, resource changes, drift, and actions. It uses the JSON data so a new binary plan timestamp does not change the digest by itself. The step summary prints `plan_sha256`, and `plan` runs end here. [Digest helper](terraform/terraform/scripts/plan-digest.py)
6. **Apply the exact plan from this run.** For `apply`, the new digest must match the value entered in GitHub. `gh api` also checks that the branch still points to `GITHUB_SHA`. Then `terraform apply` consumes the saved plan with a five-minute lock timeout and input disabled. A different digest or a moved branch stops the run before `apply`. [CI Terraform script](terraform/terraform/scripts/ci-terraform)

### Shell that provisions Docker on EC2

When `ec2_install_docker` is enabled, Terraform places the verified plugin binaries into checksum-addressed keys in S3 and renders `docker.sh.tftpl` as EC2 user data for the single instance or the fleet. The Bash template requires Amazon Linux 2023 on x86-64. Its `retry` helper runs a command up to six times total, sleeping ten seconds after each of the first five failures. It uses this for the Amazon Linux `dnf` install of Docker and AWS CLI v2 and the S3 downloads of Compose and Buildx. The script checks each checksum again before installing the plugin, sets up the `docker-compose` compatibility symlink, and removes its scratch directory on exit. [Docker Terraform resources](terraform/terraform/dev/docker.tf) · [User-data template](terraform/terraform/dev/user-data/docker.sh.tftpl)

The user-data script creates `ssm-user` when needed and preserves Session Manager’s default sudo behavior when it creates the account first. It validates the generated sudoers entry before installing it, adds `ec2-user` and `ssm-user` to the Docker group, starts and enables Docker, and prints both plugin versions. On non-fleet dev, Terraform also supplies an inline Bash heredoc via an SSM association. That block waits for cloud-init, checks Docker service status, both users’ group membership, and both plugin checksums, then runs the rendered bootstrap if a check fails. This prepares the machine for a later app deployment. [User-data template](terraform/terraform/dev/user-data/docker.sh.tftpl) · [SSM association](terraform/terraform/dev/docker.tf)

### Local Terraform wrapper scripts

These shell entrypoints are available through the Terraform Makefile for manual administration. The GitHub infrastructure job uses `ci-terraform` for its plan and apply path. [Makefile](terraform/terraform/Makefile)

| Script | Local behavior |
| --- | --- |
| [`bootstrap-state`](terraform/terraform/scripts/bootstrap-state) | Initializes and applies the bootstrap Terraform root, reads the state bucket and Region, and writes `env/backend.hcl` through a private temporary file. |
| [`init`](terraform/terraform/scripts/init) | Loads the selected environment, requires the backend configuration, and initializes Terraform with its state key. Extra arguments such as `-reconfigure` are passed through. |
| [`plan`](terraform/terraform/scripts/plan) | Removes the older saved plan first, requires the target’s variable inputs, and creates a new saved plan with a five-minute lock timeout. |
| [`apply`](terraform/terraform/scripts/apply) | Requires a saved plan and the local inputs, prints the plan, prompts for the literal `yes`, applies it, and deletes the plan after success. |
| [`output`](terraform/terraform/scripts/output) | Prints Terraform outputs. For staging it also queries the current `InService` Auto Scaling instances and prints shell-quoted SSM Session Manager commands. |
| [`destroy`](terraform/terraform/scripts/destroy) | Checks for legacy resources in the dev or shared state before teardown, removes the saved plan, and invokes `terraform destroy` for the selected state and variables. |

## 6. Where to look when a step fails

| Symptom | Start here |
| --- | --- |
| No image artifact | Read the `verify` log for tests, build, Nginx, or scan errors. Check `security-<attempt>` for available reports. PR runs skip image export. |
| Only one image reached ECR | Check both push results in `publish`. A deployable release needs both images under the same release ID. The publish summary shows both ECR digests when publishing completes. |
| Deploy failed before SSM | Check the branch, release ID, production approval, environment settings, and AWS role steps in `deploy.yml`. |
| SSM command returned an error | Use the instance ID, mode, and SSM command ID in the runner log to open command output in Systems Manager or CloudWatch. `Readiness failed` comes from EC2, while the ALB and alarm gates run in the Python coordinator on the runner. |
| Host state and stable release disagree | Compare the host’s `/opt/orderly/current/manifest.json` with the environment’s SSM Parameter Store deployment record and check the associated SSM command result. |
| Terraform apply refused the digest | Compare the apply run’s new plan summary and branch SHA with the reviewed plan. An apply run regenerates the plan and compares its digest before changing infrastructure. |
