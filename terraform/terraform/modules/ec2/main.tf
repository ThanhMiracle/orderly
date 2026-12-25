resource "aws_instance" "this" {
  ami                         = var.ec2.ami_id
  instance_type               = var.ec2.instance_type
  subnet_id                   = var.ec2.subnet_id
  associate_public_ip_address = false
  vpc_security_group_ids      = var.ec2.security_group_ids
  iam_instance_profile        = var.ec2.iam_instance_profile
  user_data                   = var.ec2.user_data

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 20
  }

  tags = merge(var.ec2.tags, {
    Name = var.ec2.name
  })

  volume_tags = merge(var.ec2.tags, {
    Name = "${var.ec2.name}-root"
  })
}
