terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.0.0"
    }
  }
}

resource "aws_launch_template" "this" {
  name_prefix   = coalesce(var.asg.launch_template_prefix, "${var.asg.name}-")
  image_id      = var.asg.ami_id
  instance_type = var.asg.instance_type
  user_data     = var.asg.user_data == null ? null : base64gzip(var.asg.user_data)

  iam_instance_profile {
    name = var.asg.instance_profile_name
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = var.asg.imds_hop_limit
  }

  network_interfaces {
    associate_public_ip_address = false
    security_groups             = var.asg.security_group_ids
  }

  block_device_mappings {
    device_name = var.asg.root_volume.device_name
    ebs {
      delete_on_termination = true
      encrypted             = true
      volume_size           = var.asg.root_volume.size
      volume_type           = "gp3"
    }
  }

  tags = var.asg.tags

  # Auto Scaling validates RunInstances permissions against the launch template.
  dynamic "tag_specifications" {
    for_each = contains(keys(var.asg.tags), "Environment") ? toset(["instance", "volume"]) : toset([])
    content {
      resource_type = tag_specifications.value
      tags          = { Environment = var.asg.tags.Environment }
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_autoscaling_group" "this" {
  name                      = var.asg.name
  min_size                  = var.asg.capacity.min
  desired_capacity          = var.asg.capacity.desired
  max_size                  = var.asg.capacity.max
  vpc_zone_identifier       = var.asg.subnet_ids
  target_group_arns         = var.asg.target_group_arns
  health_check_type         = var.asg.health_check_type
  health_check_grace_period = var.asg.health_check_grace_period
  wait_for_capacity_timeout = var.asg.wait_for_capacity_timeout

  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }

  dynamic "tag" {
    for_each = var.asg.instance_tags
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }
}
