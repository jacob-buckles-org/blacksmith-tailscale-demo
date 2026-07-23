output "target_private_ip" {
  description = "Private IP of the demo target (unreachable from the internet). Set this as the DEMO_TARGET_PRIVATE_IP repo variable."
  value       = aws_instance.target.private_ip
}

output "target_magicdns_name" {
  description = "Hostname the workflow uses over the tailnet"
  value       = var.target_hostname
}

output "demo_url" {
  description = "URL the CI job curls once on the tailnet"
  value       = "http://${var.target_hostname}:8080"
}
