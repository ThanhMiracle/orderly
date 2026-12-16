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
}

module "security_groups" {
  source = "../modules/security-group"

  vpc_id = module.vpc.vpc_id
  groups = {
    for key, group in local.security_groups : key => merge(group, {
      tags = {
        Name     = "${local.tag_prefix}-sg-${var.region_code}-${replace(key, "_", "-")}"
        Category = "network"
      }
    })
  }

  rules = merge({
    clients_to_alb = {
      direction = "ingress"
      group     = "alb"
      cidr_ipv4 = var.alb_ingress_cidr
      from_port = 80
      to_port   = 80
    }
    alb_to_ec2 = {
      direction  = "egress"
      group      = "alb"
      peer_group = "ec2"
      from_port  = var.alb_target_port
      to_port    = var.alb_target_port
    }
    ec2_from_alb = {
      direction  = "ingress"
      group      = "ec2"
      peer_group = "alb"
      from_port  = var.alb_target_port
      to_port    = var.alb_target_port
    }
    ec2_to_ssm = {
      direction  = "egress"
      group      = "ec2"
      peer_group = "ssm_endpoints"
      from_port  = 443
      to_port    = 443
    }
    ssm_from_ec2 = {
      direction  = "ingress"
      group      = "ssm_endpoints"
      peer_group = "ec2"
      from_port  = 443
      to_port    = 443
    }
    ec2_to_elasticache = {
      direction  = "egress"
      group      = "ec2"
      peer_group = "elasticache"
      from_port  = local.elasticache_port
      to_port    = local.elasticache_port
    }
    elasticache_from_ec2 = {
      direction  = "ingress"
      group      = "elasticache"
      peer_group = "ec2"
      from_port  = local.elasticache_port
      to_port    = local.elasticache_port
    }
    ec2_to_rds = {
      direction  = "egress"
      group      = "ec2"
      peer_group = "rds"
      from_port  = 5432
      to_port    = 5432
    }
    rds_from_ec2 = {
      direction  = "ingress"
      group      = "rds"
      peer_group = "ec2"
      from_port  = 5432
      to_port    = 5432
    }
    ec2_to_secrets = {
      direction  = "egress"
      group      = "ec2"
      peer_group = "secrets_manager_endpoint"
      from_port  = 443
      to_port    = 443
    }
    secrets_from_ec2 = {
      direction  = "ingress"
      group      = "secrets_manager_endpoint"
      peer_group = "ec2"
      from_port  = 443
      to_port    = 443
    }
    ec2_to_s3 = {
      direction      = "egress"
      group          = "ec2"
      prefix_list_id = aws_vpc_endpoint.s3.prefix_list_id
      from_port      = 443
      to_port        = 443
    }
    }, var.alb_certificate_arn != null ? {
    clients_to_alb_https = {
      direction = "ingress"
      group     = "alb"
      cidr_ipv4 = var.alb_ingress_cidr
      from_port = 443
      to_port   = 443
    }
    } : {}, var.nat_gateway_enabled ? {
    ec2_to_internet_https = {
      direction = "egress"
      group     = "ec2"
      cidr_ipv4 = "0.0.0.0/0"
      from_port = 443
      to_port   = 443
    }
  } : {})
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
