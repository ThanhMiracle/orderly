output "security_group_ids" {
  description = "Security group IDs keyed by the keys supplied in groups."
  value       = { for key, group in aws_security_group.this : key => group.id }
}
