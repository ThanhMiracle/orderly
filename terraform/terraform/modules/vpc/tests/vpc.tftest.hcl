mock_provider "aws" {}

variables {
  network = {
    name     = "lab-demo-dev-vpc-apse1-application"
    vpc_cidr = "10.10.0.0/16"
    subnets = {
      ap-southeast-1a = {
        public_cidr  = "10.10.1.0/24"
        private_cidr = "10.10.11.0/24"
      }
      ap-southeast-1b = {
        public_cidr  = "10.10.2.0/24"
        private_cidr = "10.10.12.0/24"
      }
    }
    tags = {
      Environment = "dev"
      Category    = "network"
    }
  }
}

run "network_layout" {
  command = plan

  assert {
    condition     = aws_vpc.this.tags["Name"] == var.network.name
    error_message = "VPC must use the requested naming convention."
  }

  assert {
    condition     = aws_vpc.this.cidr_block == var.network.vpc_cidr
    error_message = "VPC must use the requested IPv4 CIDR block."
  }

  assert {
    condition     = aws_vpc.this.enable_dns_support && aws_vpc.this.enable_dns_hostnames
    error_message = "VPC DNS support and hostnames must be enabled."
  }

  assert {
    condition     = length(aws_subnet.public) == 2 && length(aws_subnet.private) == 2 && length(aws_route_table.private) == 2
    error_message = "Expected two public subnets, two private subnets and two private route tables."
  }

  assert {
    condition     = alltrue([for subnet in aws_subnet.private : !subnet.map_public_ip_on_launch])
    error_message = "Private subnets must not auto-assign public IPv4 addresses."
  }

  assert {
    condition     = aws_route.public_internet.destination_cidr_block == "0.0.0.0/0"
    error_message = "The public route must be a default IPv4 route."
  }
}
