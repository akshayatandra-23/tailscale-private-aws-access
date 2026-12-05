data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  az = data.aws_availability_zones.available.names[0]
}

resource "aws_vpc" "demo" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "ts-demo-vpc" }
}

resource "aws_internet_gateway" "demo" {
  vpc_id = aws_vpc.demo.id
  tags   = { Name = "ts-demo-igw" }
}

# ---------- public subnet: subnet router only ----------

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.demo.id
  cidr_block              = var.public_subnet_cidr
  availability_zone       = local.az
  map_public_ip_on_launch = true

  tags = { Name = "ts-demo-public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.demo.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.demo.id
  }

  tags = { Name = "ts-demo-public-rt" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# ---------- private subnet: the internal service ----------
# No NAT gateway and no default route. The only thing that can talk to this
# subnet is something already inside the VPC, i.e. the subnet router.

resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.demo.id
  cidr_block        = var.private_subnet_cidr
  availability_zone = local.az

  tags = { Name = "ts-demo-private" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.demo.id
  tags   = { Name = "ts-demo-private-rt" }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# ---------- security groups ----------

# Subnet router: zero inbound rules. Tailscale only makes outbound connections
# (UDP 41641 for direct WireGuard, 443 to the coordination server and DERP),
# and the SG is stateful so replies come back on their own.
resource "aws_security_group" "router" {
  name        = "ts-demo-subnet-router"
  description = "Subnet router - no inbound, outbound only"
  vpc_id      = aws_vpc.demo.id

  tags = { Name = "ts-demo-subnet-router" }
}

resource "aws_vpc_security_group_egress_rule" "router_all_out" {
  security_group_id = aws_security_group.router.id
  description       = "Outbound for Tailscale control plane, DERP and package install"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# Internal service: only the router can reach it, and only on the app port.
# Terraform strips the default allow-all egress rule, and there's no route out
# of the subnet anyway, so this box can't call out to anything.
resource "aws_security_group" "app" {
  name        = "ts-demo-internal-app"
  description = "Internal app - reachable from the subnet router only"
  vpc_id      = aws_vpc.demo.id

  tags = { Name = "ts-demo-internal-app" }
}

resource "aws_vpc_security_group_ingress_rule" "app_from_router" {
  security_group_id            = aws_security_group.app.id
  description                  = "App port from the subnet router (Tailscale SNATs to the router IP)"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = aws_security_group.router.id
}

# Deliberately allowed at the AWS layer. Nobody on the tailnet has a grant for
# it, so if a test can't reach it, it's the tailnet policy that stopped it.
resource "aws_vpc_security_group_ingress_rule" "app_admin_from_router" {
  security_group_id            = aws_security_group.app.id
  description                  = "Admin port from the subnet router (blocked by tailnet policy)"
  ip_protocol                  = "tcp"
  from_port                    = var.admin_port
  to_port                      = var.admin_port
  referenced_security_group_id = aws_security_group.router.id
}
