output "repository_urls" {
  description = "Repository URLs keyed by the identifiers supplied in repository_names."
  value       = { for key, repository in aws_ecr_repository.this : key => repository.repository_url }
}

output "repository_arns" {
  description = "Repository ARNs keyed by the identifiers supplied in repository_names."
  value       = { for key, repository in aws_ecr_repository.this : key => repository.arn }
}
