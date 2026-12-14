output "public_ip" {
  description = "Elastic IP address used for outbound traffic through the NAT gateway."
  value       = aws_eip.this.public_ip
}
