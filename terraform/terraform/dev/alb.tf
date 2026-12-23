variable "alb" {
  description = "Load balancer client CIDR, target port, certificate, and DNS settings."
  type = object({
    ingress_cidr    = optional(string, "0.0.0.0/0")
    target_port     = optional(number, 8080)
    certificate_arn = optional(string)
    domain          = optional(string)
    hosted_zone_id  = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = can(cidrnetmask(var.alb.ingress_cidr))
    error_message = "Provide a valid IPv4 CIDR block for the ALB listener."
  }
}

locals {
  alb_name = "${var.common.prefix}-${var.common.project}-${var.common.environment}-alb-${var.common.region_code}"
  alb_url  = var.alb.certificate_arn == null ? "http://${module.alb.dns_name}" : "https://${var.alb.domain}"
}

module "alb" {
  source = "../modules/alb"

  alb = {
    name               = local.alb_name
    vpc_id             = module.vpc.vpc_id
    public_subnet_ids  = values(module.vpc.public_subnet_ids)
    security_group_ids = [module.security_groups.security_group_ids.alb]
    target_instance_id = one(module.ec2[*].instance_id)
    attach_instance    = !local.rolling
    certificate_arn    = var.alb.certificate_arn
    dns_alias = var.alb.hosted_zone_id == null ? null : {
      name    = var.alb.domain
      zone_id = var.alb.hosted_zone_id
    }
    target_port       = var.alb.target_port
    health_check_path = local.rolling ? "/alb-ready" : "/api/ready"
    tags = {
      Name     = "${local.tag_prefix}-alb-${var.common.region_code}-application"
      Category = "network"
    }
  }

  depends_on = [module.vpc]
}

output "alb_url" {
  description = "Public URL of the Application Load Balancer. HTTP uses the AWS-provided DNS name."
  value       = local.alb_url
}

output "alb_dns_name" {
  description = "Destination for the DNS alias or CNAME matching the ACM certificate."
  value       = module.alb.dns_name
}

moved {
  from = aws_route53_record.alb[0]
  to   = module.alb.aws_route53_record.alias[0]
}

output "alb_target_group_arn" {
  description = "ARN of the target group used to check EC2 health."
  value       = module.alb.target_group_arn
}
