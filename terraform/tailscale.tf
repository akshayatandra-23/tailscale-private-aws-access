# The tailnet policy lives in policy/tailnet-policy.hujson.tftpl so it reads
# like a normal policy file. Terraform fills in the emails and IPs and pushes it.
#
# Heads up: this REPLACES whatever policy the tailnet already has. Use a
# tailnet you don't mind overwriting (I used a fresh one just for this).
resource "tailscale_acl" "policy" {
  acl = templatefile("${path.module}/../policy/tailnet-policy.hujson.tftpl", {
    engineering_users = jsonencode(var.engineering_users)
    first_engineer    = var.engineering_users[0]
    private_cidr      = var.private_subnet_cidr
    app_ip            = var.app_private_ip
    unused_ip         = cidrhost(var.private_subnet_cidr, 11) # used only in a deny test
    app_port          = var.app_port
    admin_port        = var.admin_port
  })

  overwrite_existing_content = true
}

# One-time, pre-approved, tagged key for the subnet router.
#   - single use: if it leaks after the router joins, it's already spent
#   - 1 hour expiry: only needs to live long enough for the instance to boot
#   - tagged: the router is owned by the tag, not by my user account, so it
#     doesn't drop off the tailnet if my login expires
resource "tailscale_tailnet_key" "subnet_router" {
  reusable            = false
  ephemeral           = false
  preauthorized       = true
  expiry              = 3600
  tags                = ["tag:subnet-router"]
  description         = "aws subnet router bootstrap"
  recreate_if_invalid = "always"

  # tag:subnet-router has to exist in tagOwners before a key can carry it.
  depends_on = [tailscale_acl.policy]
}
