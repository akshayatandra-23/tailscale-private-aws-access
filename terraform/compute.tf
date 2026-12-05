data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_instance" "subnet_router" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.router.id]

  # No key pair on purpose. Admin access is Tailscale SSH, gated by the policy.

  user_data = templatefile("${path.module}/templates/subnet-router.sh.tftpl", {
    auth_key     = tailscale_tailnet_key.subnet_router.key
    hostname     = var.router_hostname
    private_cidr = var.private_subnet_cidr
  })
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required" # IMDSv2 only
  }

  root_block_device {
    encrypted = true
  }

  tags = { Name = var.router_hostname }

  # Policy has to be in place first so the route is auto-approved the moment
  # the router comes up.
  depends_on = [tailscale_acl.policy]
}

resource "aws_instance" "app" {
  ami                         = data.aws_ssm_parameter.al2023.value
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.private.id
  private_ip                  = var.app_private_ip
  associate_public_ip_address = false
  vpc_security_group_ids      = [aws_security_group.app.id]

  # This box does NOT run Tailscale. That's the point of the subnet router:
  # existing servers stay exactly as they are.
  user_data = templatefile("${path.module}/templates/app-server.sh.tftpl", {
    app_port   = var.app_port
    admin_port = var.admin_port
  })
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    encrypted = true
  }

  tags = { Name = "internal-api" }
}
