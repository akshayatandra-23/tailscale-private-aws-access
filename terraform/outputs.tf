output "router_public_ip" {
  description = "Public IP of the subnet router. Used by the validation script to prove nothing is listening on it."
  value       = aws_instance.subnet_router.public_ip
}

output "router_tailnet_name" {
  value = var.router_hostname
}

output "app_private_ip" {
  value = aws_instance.app.private_ip
}

output "app_url" {
  description = "Only works from a device on the tailnet that the policy allows."
  value       = "http://${aws_instance.app.private_ip}:${var.app_port}/"
}

output "admin_port" {
  value = var.admin_port
}

output "advertised_route" {
  value = var.private_subnet_cidr
}
