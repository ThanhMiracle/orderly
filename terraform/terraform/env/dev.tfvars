aws_region    = "ap-southeast-1"
region_code   = "apse1"
prefix        = "lab"
project       = "demo"
environment   = "dev"
cost_center   = "lab"
product_owner = "platform-team"
contact_email = "your-email@example.com"

vpc_cidr = "10.10.0.0/16"

ec2_availability_zone = "ap-southeast-1a"
instance_type         = "t3.micro"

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
