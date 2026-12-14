output "address" {
  description = "Private hostname for the PostgreSQL instance."
  value       = aws_db_instance.this.address
}

output "port" {
  description = "Port on which PostgreSQL listens."
  value       = aws_db_instance.this.port
}

output "database_name" {
  description = "Name of the initial PostgreSQL database."
  value       = aws_db_instance.this.db_name
}
