variable "ec2_install_docker" {
  description = "Install Docker and its CLI plugins on the dev Amazon Linux 2023 x86_64 instance at first launch."
  type        = bool
  default     = false
  nullable    = false
}

locals {
  docker_plugins = jsondecode(file("${path.module}/docker-plugins.json"))
  docker_plugin_keys = {
    for name, plugin in local.docker_plugins : name => "bootstrap/docker/${plugin.sha256}/${name}"
  }
  docker_plugin_arns = [for key in values(local.docker_plugin_keys) : "${module.media_bucket.bucket_arn}/${key}"]

  docker_bootstrap = var.ec2_install_docker ? templatefile("${path.module}/user-data/docker.sh.tftpl", {
    bucket = module.media_bucket.bucket_name
    region = var.aws_region
    plugins = {
      for name, object in aws_s3_object.docker_plugin : name => {
        key    = object.key
        sha256 = local.docker_plugins[name].sha256
      }
    }
  }) : null
}

resource "aws_s3_object" "docker_plugin" {
  for_each = var.ec2_install_docker ? local.docker_plugins : {}

  bucket      = module.media_bucket.bucket_name
  key         = local.docker_plugin_keys[each.key]
  source      = "${path.module}/../env/.docker-plugins/${each.key}"
  source_hash = each.value.sha256

  tags = {
    Name     = "${local.tag_prefix}-s3-${var.region_code}-${each.key}"
    Category = "storage"
  }

  lifecycle {
    precondition {
      condition     = try(filesha256("${path.module}/../env/.docker-plugins/${each.key}"), "") == each.value.sha256
      error_message = "Missing or invalid ${each.key} binary. Run make prepare-docker before planning dev."
    }
  }
}

resource "aws_ssm_association" "docker_bootstrap" {
  count = var.ec2_install_docker && !local.rolling ? 1 : 0

  name                             = "AWS-RunShellScript"
  association_name                 = "${local.ec2_name}-docker-bootstrap"
  wait_for_success_timeout_seconds = 1200

  tags = {
    Name     = "${local.tag_prefix}-ssm-${var.region_code}-docker-bootstrap"
    Category = "compute"
  }

  targets {
    key    = "InstanceIds"
    values = [module.ec2[0].instance_id]
  }

  parameters = {
    executionTimeout = "900"
    commands         = <<-SHELL
      /bin/bash <<'DOCKER_BOOTSTRAP'
      set -euo pipefail

      # Let any first-boot installation finish before checking or retrying it.
      cloud-init status --wait || echo 'Cloud-init reported an error. Checking Docker installation.'

      if systemctl is-active --quiet docker &&
        id -nG ec2-user | tr ' ' '\n' | grep -Fxq docker &&
        id -nG ssm-user | tr ' ' '\n' | grep -Fxq docker &&
        printf '%s  %s\n' \
          '${local.docker_plugins["docker-compose"].sha256}' /usr/local/lib/docker/cli-plugins/docker-compose \
          '${local.docker_plugins["docker-buildx"].sha256}' /usr/local/lib/docker/cli-plugins/docker-buildx | sha256sum --check --status; then
        echo 'Docker and its CLI plugins are already installed.'
        exit 0
      fi

      ${local.docker_bootstrap}
      DOCKER_BOOTSTRAP
    SHELL
  }
}
