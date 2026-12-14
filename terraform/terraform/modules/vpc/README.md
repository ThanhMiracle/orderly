# VPC module

Reusable IPv4 network module with public and private subnets by AZ, Internet Gateway,
public routing, one private route table per AZ, and restricted default security group.
No NAT Gateway, VPC endpoints, EC2, or flow logs are provisioned. Private subnets are
isolated from the public internet until a future NAT or other egress path is configured.
Public subnets have an IGW route but do not auto-assign public IPv4 addresses.

<!-- BEGIN_TF_DOCS -->
<!-- END_TF_DOCS -->
