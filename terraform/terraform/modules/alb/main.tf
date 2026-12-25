locals {
  tag_name = lookup(var.alb.tags, "Name", var.alb.name)
}

resource "aws_lb" "this" {
  name                       = var.alb.name
  load_balancer_type         = "application"
  internal                   = false
  ip_address_type            = "ipv4"
  subnets                    = var.alb.public_subnet_ids
  security_groups            = var.alb.security_group_ids
  drop_invalid_header_fields = true

  tags = merge({ Name = var.alb.name }, var.alb.tags)
}

resource "aws_lb_target_group" "this" {
  name        = var.alb.name
  vpc_id      = var.alb.vpc_id
  target_type = "instance"
  protocol    = "HTTP"
  port        = var.alb.target_port

  health_check {
    protocol = "HTTP"
    port     = "traffic-port"
    path     = var.alb.health_check_path
    matcher  = "200"
  }

  tags = merge(var.alb.tags, { Name = "${local.tag_name}-target-group" })
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  protocol          = "HTTP"
  port              = 80

  default_action {
    type             = var.alb.certificate_arn == null ? "forward" : "redirect"
    target_group_arn = var.alb.certificate_arn == null ? aws_lb_target_group.this.arn : null

    dynamic "redirect" {
      for_each = var.alb.certificate_arn == null ? [] : [1]
      content {
        protocol    = "HTTPS"
        port        = "443"
        status_code = "HTTP_301"
      }
    }
  }

  tags = merge(var.alb.tags, { Name = "${local.tag_name}-listener-http" })
}

resource "aws_lb_target_group_attachment" "this" {
  count            = var.alb.attach_instance ? 1 : 0
  target_group_arn = aws_lb_target_group.this.arn
  target_id        = var.alb.target_instance_id
}

moved {
  from = aws_lb_target_group_attachment.this
  to   = aws_lb_target_group_attachment.this[0]
}

resource "aws_lb_listener" "https" {
  count             = var.alb.certificate_arn == null ? 0 : 1
  load_balancer_arn = aws_lb.this.arn
  protocol          = "HTTPS"
  port              = 443
  certificate_arn   = var.alb.certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

resource "aws_route53_record" "alias" {
  count   = var.alb.dns_alias == null ? 0 : 1
  zone_id = var.alb.dns_alias.zone_id
  name    = var.alb.dns_alias.name
  type    = "A"

  alias {
    name                   = aws_lb.this.dns_name
    zone_id                = aws_lb.this.zone_id
    evaluate_target_health = true
  }
}
