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
