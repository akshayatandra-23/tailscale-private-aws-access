provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "tailscale-take-home"
      Owner     = var.owner
      ManagedBy = "terraform"
    }
  }
}

# Credentials come from the environment so nothing sensitive lives in the repo:
#   TAILSCALE_API_KEY   (or TAILSCALE_OAUTH_CLIENT_ID + TAILSCALE_OAUTH_CLIENT_SECRET)
#   TAILSCALE_TAILNET   ("-" means the tailnet the key belongs to)
provider "tailscale" {}
