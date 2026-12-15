output "primary_endpoint" {
  description = "Private DNS hostname for reads and writes."
  value       = aws_elasticache_replication_group.this.primary_endpoint_address
}

output "port" {
  description = "Valkey TLS port."
  value       = aws_elasticache_replication_group.this.port
}
