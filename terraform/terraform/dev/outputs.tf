output "vpc_id" {
  description = "ID of the VPC."
  value       = module.vpc.vpc_id
}

output "vpc_cidr" {
  description = "IPv4 CIDR of the VPC."
  value       = module.vpc.vpc_cidr
}

output "internet_gateway_id" {
  description = "ID of the Internet Gateway."
  value       = module.vpc.internet_gateway_id
}

output "public_subnet_ids" {
  description = "Public subnet IDs keyed by Availability Zone."
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnet IDs keyed by Availability Zone."
  value       = module.vpc.private_subnet_ids
}

output "public_route_table_id" {
  description = "ID of the shared public route table."
  value       = module.vpc.public_route_table_id
}

output "private_route_table_ids" {
  description = "Private route table IDs keyed by Availability Zone."
  value       = module.vpc.private_route_table_ids
}

output "default_security_group_id" {
  description = "ID of the restricted default security group."
  value       = module.vpc.default_security_group_id
}

output "ec2_instance_id" {
  description = "ID of the private dev EC2 instance."
  value       = module.ec2.instance_id
}

output "ec2_private_ip" {
  description = "Private IPv4 address of the dev EC2 instance."
  value       = module.ec2.private_ip
}

output "ec2_ssm_command" {
  description = "AWS CLI command to start a Session Manager session on the dev EC2 instance."
  value       = "aws ssm start-session --region ${var.aws_region} --target ${module.ec2.instance_id}"
}

output "alb_url" {
  description = "Public HTTP URL of the dev Application Load Balancer."
  value       = "http://${module.alb.dns_name}"
}

output "alb_target_group_arn" {
  description = "ARN of the target group used to check EC2 health."
  value       = module.alb.target_group_arn
}

output "nat_gateway_public_ip" {
  description = "Public IPv4 address used for NAT gateway egress when enabled."
  value       = var.nat_gateway_enabled ? module.nat_gateway[0].public_ip : null
}

output "media_bucket_name" {
  description = "Name of the private S3 bucket for application media."
  value       = module.media_bucket.bucket_name
}

output "elasticache_endpoint" {
  description = "Private ElastiCache primary hostname."
  value       = module.elasticache.primary_endpoint
}

output "elasticache_port" {
  description = "ElastiCache TLS port."
  value       = module.elasticache.port
}

output "redis_url" {
  description = "TLS connection URL for the application's REDIS_URL."
  value       = local.redis_url
}

output "app_config_secret_arn" {
  description = "ARN of the runtime configuration secret for APP_CONFIG_SECRET_ID in GitHub Actions."
  value       = module.app_config_secret.secret_arn
}

output "db_host" {
  description = "Private RDS hostname for DB_HOST."
  value       = module.rds.address
}

output "db_port" {
  description = "PostgreSQL port for DB_PORT."
  value       = module.rds.port
}

output "db_name" {
  description = "PostgreSQL database name for DB_NAME."
  value       = module.rds.database_name
}

output "db_secret_arn" {
  description = "ARN of the Secrets Manager secret for APP_SECRET_ID."
  value       = module.database_secret.secret_arn
}
