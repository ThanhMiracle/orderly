# VPC module

Reusable IPv4 network module with public and private subnets by AZ, Internet Gateway,
public routing, one private route table per AZ, and restricted default security group.
No NAT Gateway, VPC endpoints, EC2, or flow logs are provisioned. Private subnets are
isolated from the public internet until a future NAT or other egress path is configured.
Public subnets have an IGW route but do not auto-assign public IPv4 addresses.

Pass the VPC CIDR and subnet CIDRs by Availability Zone in the `network` object.

```hcl
module "vpc" {
  source = "../modules/vpc"

  network = {
    name     = "orderly-vpc"
    vpc_cidr = "10.10.0.0/16"
    subnets = {
      ap-southeast-1a = {
        public_cidr  = "10.10.1.0/24"
        private_cidr = "10.10.11.0/24"
      }
    }
  }
}
```

<!-- BEGIN_TF_DOCS -->
<!-- END_TF_DOCS -->
