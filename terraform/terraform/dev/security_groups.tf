locals {
  security_groups = {
    alb = {
      name        = "${local.alb_name}-sg"
      description = "Public application load balancer"
    }
    ec2 = {
      name        = "${local.ec2_name}-sg"
      description = "Private application instance"
    }
    ssm_endpoints = {
      name        = "${local.ec2_name}-ssm-endpoints-sg"
      description = "Systems Manager interface endpoints"
    }
    elasticache = {
      name        = "${local.elasticache_name}-sg"
      description = "Private application Valkey cache"
    }
    rds = {
      name        = "${local.db_identifier}-sg"
      description = "Private application PostgreSQL database"
    }
    secrets_manager_endpoint = {
      name        = "${local.db_identifier}-secrets-endpoint-sg"
      description = "Private Secrets Manager interface endpoint"
    }
  }

  ingress_rules = merge(
    {
      clients_to_alb       = { sg = "alb", cidr_ipv4 = var.alb.ingress_cidr, port = 80 }
      ec2_from_alb         = { sg = "ec2", source = "alb", port = var.alb.target_port }
      ssm_from_ec2         = { sg = "ssm_endpoints", source = "ec2", port = 443 }
      elasticache_from_ec2 = { sg = "elasticache", source = "ec2", port = local.elasticache_port }
      rds_from_ec2         = { sg = "rds", source = "ec2", port = 5432 }
      secrets_from_ec2     = { sg = "secrets_manager_endpoint", source = "ec2", port = 443 }
    },
    var.alb.certificate_arn == null ? {} : {
      clients_to_alb_https = { sg = "alb", cidr_ipv4 = var.alb.ingress_cidr, port = 443 }
    },
  )

  egress_rules = merge(
    {
      alb_to_ec2         = { sg = "alb", destination = "ec2", port = var.alb.target_port }
      ec2_to_ssm         = { sg = "ec2", destination = "ssm_endpoints", port = 443 }
      ec2_to_elasticache = { sg = "ec2", destination = "elasticache", port = local.elasticache_port }
      ec2_to_rds         = { sg = "ec2", destination = "rds", port = 5432 }
      ec2_to_secrets     = { sg = "ec2", destination = "secrets_manager_endpoint", port = 443 }
      ec2_to_s3          = { sg = "ec2", prefix_list_id = aws_vpc_endpoint.s3.prefix_list_id, port = 443 }
    },
    var.nat_gateway.enabled ? {
      ec2_to_internet_https = { sg = "ec2", cidr_ipv4 = "0.0.0.0/0", port = 443 }
    } : {},
  )
}

module "security_groups" {
  source = "../modules/security-group"

  security_group = {
    vpc_id = module.vpc.vpc_id
    groups = {
      for key, group in local.security_groups : key => merge(group, {
        tags = {
          Name     = "${local.tag_prefix}-sg-${var.common.region_code}-${replace(key, "_", "-")}"
          Category = "network"
        }
      })
    }

    ingress_rules = local.ingress_rules
    egress_rules  = local.egress_rules
  }
}

moved {
  from = aws_security_group.ec2
  to   = module.security_groups.aws_security_group.this["ec2"]
}

moved {
  from = aws_security_group.ssm_endpoints
  to   = module.security_groups.aws_security_group.this["ssm_endpoints"]
}

moved {
  from = aws_security_group.rds
  to   = module.security_groups.aws_security_group.this["rds"]
}

moved {
  from = aws_security_group.secrets_manager_endpoint
  to   = module.security_groups.aws_security_group.this["secrets_manager_endpoint"]
}

moved {
  from = aws_vpc_security_group_egress_rule.ec2_to_ssm
  to   = module.security_groups.aws_vpc_security_group_egress_rule.this["ec2_to_ssm"]
}

moved {
  from = aws_vpc_security_group_ingress_rule.ssm_from_ec2
  to   = module.security_groups.aws_vpc_security_group_ingress_rule.this["ssm_from_ec2"]
}

moved {
  from = aws_vpc_security_group_egress_rule.ec2_to_rds
  to   = module.security_groups.aws_vpc_security_group_egress_rule.this["ec2_to_rds"]
}

moved {
  from = aws_vpc_security_group_ingress_rule.rds_from_ec2
  to   = module.security_groups.aws_vpc_security_group_ingress_rule.this["rds_from_ec2"]
}

moved {
  from = aws_vpc_security_group_egress_rule.ec2_to_secrets
  to   = module.security_groups.aws_vpc_security_group_egress_rule.this["ec2_to_secrets"]
}

moved {
  from = aws_vpc_security_group_ingress_rule.secrets_from_ec2
  to   = module.security_groups.aws_vpc_security_group_ingress_rule.this["secrets_from_ec2"]
}

moved {
  from = aws_vpc_security_group_egress_rule.ec2_to_s3
  to   = module.security_groups.aws_vpc_security_group_egress_rule.this["ec2_to_s3"]
}
