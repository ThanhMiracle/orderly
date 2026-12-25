output "state_bucket" {
  description = "S3 bucket used by the shared and environment backends."
  value       = aws_s3_bucket.state.bucket
}

output "state_region" {
  description = "Region of the state bucket."
  value       = var.common.aws_region
}
