terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.0.0"
    }
  }
}

resource "aws_sns_topic" "this" {
  name = var.sns.name
  tags = var.sns.tags
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.sns.email_address == null ? 0 : 1
  topic_arn = aws_sns_topic.this.arn
  protocol  = "email"
  endpoint  = var.sns.email_address
}
