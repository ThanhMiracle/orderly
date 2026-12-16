output "name" {
  description = "IAM role name used when attaching permission policies."
  value       = aws_iam_role.this.name
}

output "arn" {
  description = "IAM role ARN passed to GitHub Actions."
  value       = aws_iam_role.this.arn
}
