output "state_bucket" {
  description = "S3 bucket used by shared and dev backends."
  value       = aws_s3_bucket.state.bucket
}

output "state_region" {
  description = "Region of the state bucket."
  value       = var.aws_region
}
