variable "aws_region" {
  description = "AWS region to build the demo VPC in."
  type        = string
  default     = "us-east-1"
}

variable "owner" {
  description = "Goes into the Owner tag on every AWS resource so it's easy to find and clean up."
  type        = string
}

variable "engineering_users" {
  description = "Tailscale login emails that belong in group:engineering. The first one is also used in the policy tests."
  type        = list(string)

  validation {
    condition     = length(var.engineering_users) > 0
    error_message = "Add at least one engineer email, otherwise nobody can reach the service."
  }
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  description = "Only the subnet router lives here. It needs outbound internet, nothing inbound."
  type        = string
  default     = "10.20.1.0/24"
}

variable "private_subnet_cidr" {
  description = "Private subnet the router advertises to the tailnet. No internet route at all."
  type        = string
  default     = "10.20.2.0/24"
}

variable "app_private_ip" {
  description = "Fixed IP for the internal service so the policy can point at one host instead of the whole subnet."
  type        = string
  default     = "10.20.2.10"
}

variable "app_port" {
  type    = number
  default = 8080
}

variable "admin_port" {
  description = "Second port on the app server, standing in for an admin/metrics endpoint. The security group allows it from the router, the tailnet policy does not. That's how the deny test proves Tailscale is doing the blocking, not AWS."
  type        = number
  default     = 9100
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "router_hostname" {
  description = "Name the subnet router shows up as in the tailnet (and in MagicDNS)."
  type        = string
  default     = "aws-subnet-router"
}
