# Terraform AWS lab

See [Terraform OIDC](TERRAFORM_OIDC.md) for GitHub Actions setup, plan review and manual apply.

Reusable VPC, security group, EC2, ECR, ALB, NAT gateway, S3, PostgreSQL RDS, KMS, and Secrets Manager modules, separate shared infrastructure, and one remote state per environment.
This is a lab starter, not a production-hardened baseline.

## Layout

```text
terraform/
├── env/
│   ├── bootstrap.tfvars
│   ├── shared.tfvars
│   ├── dev.tfvars
│   ├── staging.tfvars.example
│   ├── production.tfvars.example
│   └── backend.hcl.example
├── modules/vpc/
│   ├── versions.tf
│   ├── main.tf
│   ├── subnets.tf
│   ├── routes.tf
│   ├── variables.tf
│   ├── outputs.tf
│   └── tests/vpc.tftest.hcl
├── modules/ec2/       # EC2 instance in a caller-provided private subnet
├── modules/ecr/       # Private repositories and optional IAM role policies
├── modules/elasticache/ # Private single-node Valkey cache and subnet group
├── modules/alb/       # Public HTTP Application Load Balancer with one EC2 target
├── modules/nat-gateway/  # Public NAT gateway and private route table entries
├── modules/s3/        # Private, versioned S3 bucket
├── modules/rds/       # PostgreSQL instance and DB subnet group
├── modules/kms/       # Symmetric encryption key with automatic rotation and an alias
├── modules/secrets-manager/ # KMS-encrypted secret with a write-only value
├── modules/security-group/  # VPC security groups and ingress and egress rules
├── shared/
│   ├── bootstrap-state/  # local state for the bucket, GitHub OIDC and Terraform CI roles
│   ├── provider.tf
│   ├── backend.tf
│   ├── main.tf           # account-wide monthly Budget Alert
│   ├── variables.tf
│   └── outputs.tf
├── dev/                  # One root module with inputs and outputs grouped by service
│   ├── provider.tf
│   ├── backend.tf
│   ├── variables.tf      # Shared region, naming and tagging inputs
│   ├── vpc.tf
│   ├── security_groups.tf
│   ├── nat.tf
│   ├── alb.tf
│   ├── ec2.tf
│   ├── docker.tf
│   ├── ecr.tf
│   ├── s3.tf
│   ├── rds.tf
│   ├── elasticache.tf
│   ├── iam.tf
│   ├── kms.tf
│   ├── secrets.tf
│   ├── app-config.tf
│   └── github-actions.tf
├── scripts/
├── Makefile
├── .gitignore
├── .tflint.hcl
├── .checkov.yml
└── .terraform-docs.yml
```

## Prerequisites

- Terraform exactly 1.16.0 and AWS provider exactly 6.0.0.
- Bash, GNU Make; AWS CLI for verifying credentials.
- Optional: TFLint >= 0.46, Checkov, terraform-docs.
- AWS credentials configured through an AWS CLI profile, SSO or other supported credential chain.
  Do not store access keys in Terraform files. Dev provisioning needs EC2 and VPC access, IAM role
  and profile management including `iam:PassRole`, S3 bucket management, RDS, Secrets Manager,
  KMS, and Elastic Load Balancing access. The default EC2 AMI lookup requires `ssm:GetParameter`. Docker setup uses a
  Systems Manager State Manager association, which the deployment identity must be able to manage.
  Bootstrap needs S3 and IAM access for the state bucket, OIDC provider and Terraform CI roles. The optional shared root also needs AWS Budgets access.

## 1. Edit config and create the backend once

Edit `env/bootstrap.tfvars`, `env/shared.tfvars` and `env/dev.tfvars` to set your naming,
region, cost center, owner and contact. Replace the placeholder budget email before applying shared.
Set region and naming in `common`, VPC and Availability Zones in `network`, and service settings
in objects such as `ec2`, `alb`, and `rds`.

```hcl
network = {
  vpc_cidr = "10.10.0.0/16"
  azs      = ["ap-southeast-1a", "ap-southeast-1b"]
}
```

The order of `network.azs` assigns public subnet numbers from 1 and private subnet numbers
from 11, using eight additional CIDR bits. Use `network.subnets` in place of `network.azs`
to supply explicit `public_cidr` and `private_cidr` values keyed by zone.
Ensure the AZs exist in the selected region.

Set `terraform_ci.plan_workloads` to the actual workload prefixes, including the environment suffix.
Keep the bootstrap bucket naming inputs stable. If the bucket, OIDC provider or roles already exist,
[check state ownership and import existing resources](TERRAFORM_OIDC.md#chuyển-state-cũ) before running bootstrap.

```bash
aws sts get-caller-identity
make bootstrap-state
```

Bootstrap creates the versioned, encrypted, private state bucket, the GitHub OIDC provider and
the configured Terraform CI roles. The bucket enforces TLS and has `force_destroy = true` for lab teardown.
The bucket and provider both have `prevent_destroy = true`. Back up the local state
`shared/bootstrap-state/terraform.tfstate` securely outside Git. The script generates
`env/backend.hcl` with the bucket name and region.

For GitHub Actions, read `terraform_ci_github_variables` from the bootstrap root and set the
variables on `terraform-<target>`. Use `terraform_plan_github_variables` for `terraform-plan-<target>`.
See [Terraform CI setup](TERRAFORM_OIDC.md#github-actions-plan-and-approval) for environment secrets and required reviewers.

## 2. Optionally deploy the budget

The `shared` root is optional. Run it for accounts where you want Terraform to manage the budget and cost alerts. It has its own state, separate from OIDC and the workload environments.

```bash
make init ENV=shared
make plan ENV=shared
make apply ENV=shared

make destroy ENV=shared
```

`shared` has a monthly AWS account-wide cost budget, initially USD 20. It sends actual-spend email
alerts above 50%, 80%, and 100%, plus a forecasted alert above 100%. It covers all account costs,
not just dev or the VPC. It does not stop or cap spending; AWS cost data and alerts can be delayed.
It can be changed in `env/shared.tfvars` and reapplied as needed.

## 3. Deploy the dev environment

Use the Git-ignored `env/<environment>.tfvars.secret` file for both `db_password`
and `admin_password`. The latter sets the initial password for `admin@orderly.vn`
and must contain 16 to 128 characters. Keep the existing database password.
Use a different admin password in each environment. Shared requires neither password.

For example, add this entry to `env/staging.tfvars.secret` and replace the empty value.

```hcl
admin_password = ""
```

Keep `rds.password_version` and `secrets_manager.admin_password_version` in the regular environment
file, such as `env/staging.tfvars`. The admin version defaults to 1. This creates
a missing administrator and preserves an existing password. To change an existing
password, increase `secrets_manager.admin_password_version` to 2 for the first change and increment
it for each subsequent change. Plan and apply Terraform with matching inputs,
then deploy the new application release. The seed updates the password only
when the configured version exceeds the database version.

When running Terraform through GitHub Actions, configure matching `TF_ADMIN_PASSWORD` and
`TF_DB_PASSWORD` secrets on both the plan and apply environments. Keep the non-secret settings
in the target branch's `env/<environment>.tfvars` file. Use the matching example when preparing
a new configuration. Staging also requires `secretsmanager:GetRandomPassword` for the demo credentials.

```bash
cp -n env/dev.tfvars.secret.example env/dev.tfvars.secret
chmod 600 env/dev.tfvars.secret
```

Dev plan, apply, and destroy load the password file. The saved plan omits the password, so use
the same file contents for both plan and apply. [Terraform write-only arguments](https://developer.hashicorp.com/terraform/language/manage-sensitive-data)

```bash
make prepare-docker
make init ENV=dev
make init ENV=dev INIT_ARGS="-reconfigure"
make plan ENV=dev
make apply ENV=dev
make output ENV=dev

make destroy ENV=dev

aws --profile thanh-staging --region ap-southeast-1 \
  ssm start-session --target i-xxxxxxxxxxxxxxxxx
```

Or manually:

```bash
cd dev
terraform init -backend-config=../env/backend.hcl
terraform plan -var-file=../env/dev.tfvars -var-file=../env/dev.tfvars.secret -out=tfplan
terraform show tfplan
terraform apply -var-file=../env/dev.tfvars.secret tfplan
```

Bare `terraform init` may prompt for bucket and region on first use because backend config cannot read tfvars.
Review the saved plan before applying. The Makefile requires an explicit `yes` for saved plan apply.

Dev launches one `t3.micro` instance in the `ap-southeast-1a` private subnet with a 20 GiB encrypted
`gp3` root volume. IMDSv2 is required with a response hop limit of 2 for containers. Set
`ec2.availability_zone` and `ec2.instance_type` in `env/dev.tfvars` to change placement or size.
The default AMI comes from the Amazon Linux 2023 x86_64 public parameter. A newer AMI can cause
Terraform to replace the instance on a subsequent apply. Set `ec2_ami_id` to pin a compatible AMI
with a current SSM Agent.

The instance has no public IPv4 address and accepts HTTP traffic from the ALB security group. Its IAM instance profile and the `ssm`
and `ssmmessages` interface endpoints in its private subnet provide Session Manager access. To
start a session, use an AWS identity authorized for Session Manager and install the Session Manager
plugin locally. [AWS Session Manager documentation](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html)

Terraform displays `ec2_ssm_command` after apply. To print just the command from the Terraform project root, run

```bash
terraform -chdir=dev output -raw ec2_ssm_command
```

For staging, run `AWS_PROFILE=thanh-staging make output ENV=staging` from the Terraform project root.
It prints a Session Manager command for every EC2 instance currently in service in the staging
Auto Scaling group. The AWS identity used by the command needs permission to describe Auto Scaling groups.

### Application Load Balancer and NAT gateway

The public ALB listens on HTTP port 80 in both public Availability Zones. It forwards traffic to
the private EC2 instance on `alb.target_port`, which defaults to 8080 for the Compose `web`
service. The EC2 security group allows that port from the ALB security group. The target group
checks `/api/ready` on the same port. `alb_ingress_cidr` sets the IPv4 client range.
[AWS ALB security group rules](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-update-security-groups.html)

Run `make init ENV=dev` to load the new modules before planning. Once the infrastructure is
applied and the app is listening on EC2, print the web URL and check target health.

```bash
terraform -chdir=dev output -raw alb_url
aws elbv2 describe-target-health --region ap-southeast-1 \
  --target-group-arn "$(terraform -chdir=dev output -raw alb_target_group_arn)"
```

With `nat_gateway = { enabled = true }`, dev places one NAT gateway with an Elastic IP in the public
subnet in EC2's Availability Zone. Both private route tables send default IPv4 traffic through
that gateway, and the EC2 security group allows outbound HTTPS. Set the flag to `false` to
skip the NAT gateway, its Elastic IP, the default routes, and public HTTPS egress. The ALB and
existing VPC endpoints have their own network paths. [AWS NAT gateway documentation](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway.html)

The ALB and NAT gateway can incur charges. [ALB pricing](https://aws.amazon.com/elasticloadbalancing/pricing/) · [NAT gateway pricing](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-pricing.html)

### Docker on private EC2

Run `make prepare-docker` once per local checkout before planning dev with Docker enabled. It uses
Python 3 to download and verify the pinned Compose and Buildx plugins. A dev destroy leaves
these local files in place, and Terraform uploads them again when you recreate dev. On first
boot, EC2 user data automatically installs Docker and downloads the plugins through the S3
gateway endpoint. It retries transient failures accessing the Amazon Linux repository or the
plugins in S3. [AWS EC2 user data documentation](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html)
[AWS private access to AL2023 packages](https://docs.aws.amazon.com/mgn/latest/ug/preparing-environments.html)

The bootstrap targets the default Amazon Linux 2023 x86_64 AMI. Set `ec2.install_docker` to `false`
for a custom AMI that provides its own setup. The bootstrap grants `ec2-user` and `ssm-user`
access to Docker through the `docker` group, which grants root-equivalent access to the host.
[Docker Linux post-installation documentation](https://docs.docker.com/engine/install/linux-postinstall)

The apply also creates a State Manager association targeting the dev EC2 instance. It waits for
cloud-init, checks for Docker and the pinned plugins, and runs the same installer if they are missing.
This also sets up Docker on an existing instance whose first boot has already passed. Terraform
waits for the association to succeed when creating it. [AWS State Manager documentation](https://docs.aws.amazon.com/systems-manager/latest/userguide/state-manager-associations-creating.html)

After apply, open a fresh SSM session and run `docker ps` and `docker compose version` to verify
access without `sudo`. The enabled NAT gateway provides outbound HTTPS for public container registries.

### Private ECR repositories and GitHub Actions roles

Each workload state creates its own immutable backend and web repositories and GitHub
publish and deploy roles. Run `make bootstrap-state` first. Set `github_oidc_role.repository` and
`github_oidc_role.repository_ids` in the workload variables. Staging and production require delivery.
Dev enables delivery when a repository is configured unless `delivery.enabled` explicitly overrides it. Read `github_publish_variables` and `github_deploy_variables` from the workload's
outputs and set them on `publish-<env>` and `<env>` respectively.
See [delivery and state migration](DELIVERY.md) for existing resources.

To reuse the module in another environment, supply repository names and optionally grant existing
IAM roles access to all repositories in that module instance. Each role gets pull access by default.

```hcl
module "images" {
  source = "../modules/ecr"

  ecr = {
    repository_names = { api = "example/api", worker = "example/worker" }
    role_access = {
      runtime = { role_name = "example-runtime", policy_name = "pull-images" }
      ci      = { role_name = "example-ci", policy_name = "publish-images", allow_push = true }
    }
  }
}
```

Use `module.images.repository_urls["api"]` for Docker and `module.images.repository_arns["api"]` for IAM.
Image tags are immutable.

### ElastiCache for Valkey

Dev runs one Valkey node in the EC2 Availability Zone with cluster mode disabled, TLS required
and encryption at rest. The cache security group allows TCP 6379 from the application security
group. Access relies on this network restriction. The single node has no failover replica.
Set `elasticache.node_type` in `env/dev.tfvars` to change the node size.

```bash
terraform -chdir=dev output -raw elasticache_endpoint
terraform -chdir=dev output -raw redis_url
```

Terraform writes the complete `redis_url` value to the application configuration secret. Redeploy
after an endpoint change. The API readiness check at `/api/ready` pings Valkey and PostgreSQL.

### Application configuration in Secrets Manager

Edit `common.aws_region`, `alb.target_port`, `app.cookie_secure`, and `app.seed_demo_data` in
`env/dev.tfvars`. Terraform also includes the database secret ARN, media bucket name, and Redis
URL from the dev stack. After applying, set the GitHub Actions repository variable
`APP_CONFIG_SECRET_ID` to the output of `terraform -chdir=dev output -raw app_config_secret_arn`.
EC2 reads the web port and configuration version from Secrets Manager before starting Compose.
The API, worker, and migration containers use the instance role to retrieve that version directly
at startup. Redeploy after applying configuration changes. The deployment ignores existing
`.env` files and does not write a replacement.

### Private PostgreSQL and database credentials

Dev creates a single-AZ PostgreSQL 16 instance with encrypted storage and a subnet group spanning the
private Availability Zones. The database accepts TCP 5432 from the application EC2 security group.
The instance role reads the database, application configuration and admin secrets through
a private Secrets Manager endpoint. Staging also has a separate demo account secret. Dev uses the
same customer and barista passwords as local Compose. [Seed accounts](../../README.md#tài-khoản-seed-trên-aws)
The KMS policy on the role limits decryption to these secrets through Secrets Manager.

Set `rds.instance_class` in `env/dev.tfvars` to choose the RDS instance class. Dev uses
`db.t4g.micro` and retains automated backups for one day via `db_backup_retention_period`.
AWS lists `db.t4g.micro` and `db.t3.micro` for PostgreSQL on the Free plan. [Amazon RDS Free Tier](https://aws.amazon.com/rds/free/)

The dev root uses the reusable `modules/kms` and `modules/secrets-manager` modules in `dev/kms.tf`
and `dev/secrets.tf`. If you deployed the earlier root-level resources, rerun `make init ENV=dev`
before planning. Terraform's `moved` blocks carry the existing key, alias, secret, and secret version
to their child module addresses. [Terraform module refactoring documentation](https://developer.hashicorp.com/terraform/language/modules/develop/refactoring)

Terraform writes `db_secret_arn` to the application configuration as `APP_SECRET_ID`.
At startup the backend uses it to read the current database secret and loads its
`database_url` field into `DATABASE_URL`. This PostgreSQL URL includes `sslmode=require`.

To change the password, update `env/dev.tfvars.secret`, increment `rds.password_version` in
`env/dev.tfvars`, then plan and apply. The secret version is published after Terraform updates RDS.
Restart the backend containers so they load the new credentials.

The database, backups, EC2 instance, EBS volume, interface endpoints, secret, and KMS key can incur charges.

### S3 media access from EC2

The dev root calls `modules/s3` from `dev/s3.tf` to create the private, versioned media bucket
with SSE-S3 encryption and a TLS-only bucket policy. The earlier root-level bucket resources move
to the child module addresses through `moved` blocks.
The existing EC2 role can list the configured S3 prefix and read or write objects under it. A gateway
endpoint in the private route tables gives EC2 a path to S3, and its security group allows HTTPS
to the regional S3 prefix list. [AWS S3 gateway endpoint documentation](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-endpoints-s3.html)

Set `s3.media_prefix` in `env/dev.tfvars` to choose the folder. It defaults to `media`. Use a relative
path such as `uploads/customer-data`. Terraform adds `/*` to the policy entries. The application
must use the same prefix when constructing S3 object keys.

Get the bucket name from the Terraform project root after apply.

```bash
terraform -chdir=dev output -raw media_bucket_name
```

To verify access from an SSM session on the instance, run `aws s3 ls s3://YOUR_BUCKET/YOUR_PREFIX/ --region ap-southeast-1`
with that bucket name and prefix. A newly created bucket returns an empty listing.

## Network defaults

| AZ | Public subnet | Private subnet |
|---|---|---|
| ap-southeast-1a | 10.10.1.0/24 | 10.10.11.0/24 |
| ap-southeast-1b | 10.10.2.0/24 | 10.10.12.0/24 |

VPC CIDR: `10.10.0.0/16`. A single Internet Gateway and public route table serve both public subnets.
Each private subnet gets its own route table with a default IPv4 route when the NAT gateway is
enabled. Public IPv4 auto-assignment is disabled in all subnets. Default security group rules are
removed for the new VPC. DNS support and hostnames are enabled.

AWS-managed default networking components may still be created automatically with the VPC.
Dev configures the application security groups and rules in `dev/security_groups.tf`. Rerun
`make init ENV=dev` before the next plan to load the security group module. Terraform `moved`
blocks transfer the existing groups and rules to the child module addresses.
The instance security group allows HTTPS to the Systems Manager and Secrets Manager endpoints and
the regional S3 prefix list. It also allows PostgreSQL traffic to RDS, Valkey traffic to ElastiCache
and HTTPS internet egress when NAT is enabled. The S3 gateway endpoint handles traffic to regional S3
and applies its own access policy.

## State layout

```text
s3://<state-bucket>/
├── dev/terraform.tfstate
├── dev/terraform.tfstate.tflock      # transient while locked
├── staging/terraform.tfstate
├── staging/terraform.tfstate.tflock
├── production/terraform.tfstate
├── production/terraform.tfstate.tflock
├── shared/terraform.tfstate
└── shared/terraform.tfstate.tflock   # transient while locked
```

The remote roots use native S3 lockfiles. The state backend identity needs bucket ListBucket,
GetObject/PutObject on the state keys and GetObject/PutObject/DeleteObject on the corresponding
`.tflock` keys. Lockfile deletion is required to release locks. Do not grant state deletion unless needed.
The VPC, private EC2 instance, media bucket, database, and secret metadata share dev's state.
Never initialize two separate roots with the same backend key.

## Tags

Every AWS resource that supports tags in the pinned provider receives seven standard tags.
The same convention applies to the EC2 root volume.

| Tag | Value |
| --- | --- |
| `Name` | `<prefix>-<project>-<environment>-<service>-<region_code>-<purpose>` |
| `Environment` | `var.environment` |
| `SensitiveData` | `"false"` by default. The state bucket, RDS, ElastiCache, Secrets Manager and the KMS key use `"true"`. |
| `Category` | `network`, `compute`, `storage`, `database`, `security`, `container`, `cost-management` or `infrastructure` |
| `Cost` | `var.cost_center` |
| `ProductOwner` | `var.product_owner` |
| `Contact` | `var.contact_email` |

Provider `default_tags` supplies the common values. Each resource or module sets its own
`Name` and `Category`. For example, the VPC uses `lab-demo-dev-vpc-apse1-application`
and its internet gateway uses `lab-demo-dev-vpc-apse1-application-igw`.
AWS resource identifiers remain independent of the display tags. Subnets also retain `Tier`.

## QA

```bash
make fmt
make fmt-check
make validate-all
make test
make tflint
make checkov
make docs
```

The VPC, bootstrap and application role tests plan offline. Checkov reports findings without global
suppression. Lab-specific omissions (e.g. VPC Flow Logs, S3 KMS encryption, access logs or replication)
may trigger findings; review and address them before production use. SSE-S3 encryption is enabled.
Commit generated `.terraform.lock.hcl` files for root modules after initialization.

## Destroy dev only

```bash
make destroy ENV=dev
```

This removes the dev publish and deploy roles with the dev infrastructure. The state bucket, GitHub OIDC provider, Terraform CI roles and optional shared budget survive. To remove the budget explicitly, use
`make destroy ENV=shared`. The bootstrap state bucket is intentionally not managed by either command.
Do not delete the bucket or local bootstrap state while remote environments depend on it.
The media bucket must be empty, including object versions and delete markers, before it can be destroyed.
RDS creates a final snapshot by default. Set `rds.skip_final_snapshot` to `true` in `env/dev.tfvars` and
apply that setting before destroy if the dev database is disposable.
Xem [Terraform cho CI/CD Orderly](DELIVERY.md) để cấu hình ECR, OIDC và state staging hoặc production. Các ví dụ dev bên dưới mô tả cấu hình một máy.

