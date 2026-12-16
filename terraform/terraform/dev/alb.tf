variable "alb_ingress_cidr" {
  description = "IPv4 CIDR allowed to reach the public dev ALB listener."
  type        = string
  default     = "0.0.0.0/0"
  nullable    = false

  validation {
    condition     = can(cidrnetmask(var.alb_ingress_cidr))
    error_message = "Provide a valid IPv4 CIDR block for the ALB listener."
  }
}

variable "alb_target_port" {
  description = "HTTP port published by the application on the private EC2 instance."
  type        = number
  default     = 8080
  nullable    = false
}

locals {
  alb_name = "${var.prefix}-${var.project}-${var.environment}-alb-${var.region_code}"
  alb_url  = var.alb_certificate_arn == null ? "http://${module.alb.dns_name}" : "https://${var.alb_domain}"
}

module "alb" {
  source = "../modules/alb"

  name               = local.alb_name
  vpc_id             = module.vpc.vpc_id
  public_subnet_ids  = values(module.vpc.public_subnet_ids)
  security_group_ids = [module.security_groups.security_group_ids.alb]
  target_instance_id = one(module.ec2[*].instance_id)
  attach_instance    = !local.rolling
  certificate_arn    = var.alb_certificate_arn
  dns_alias = var.alb_hosted_zone_id == null ? null : {
    name    = var.alb_domain
    zone_id = var.alb_hosted_zone_id
  }
  target_port        = var.alb_target_port
  health_check_path  = local.rolling ? "/alb-ready" : "/api/ready"
  tags = {
    Name     = "${local.tag_prefix}-alb-${var.region_code}-application"
    Category = "network"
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
