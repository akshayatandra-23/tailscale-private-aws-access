TF := terraform -chdir=terraform

.PHONY: help init plan apply validate destroy fmt check-env

help:
	@echo "make init      - terraform init"
	@echo "make plan      - show what will be built"
	@echo "make apply     - build it (policy, auth key, VPC, two EC2s)"
	@echo "make validate  - run the checks from this laptop, save evidence"
	@echo "make destroy   - tear it all down"

check-env:
	@test -n "$$TAILSCALE_API_KEY$$TAILSCALE_OAUTH_CLIENT_ID" || (echo "set TAILSCALE_API_KEY (or OAuth client vars)"; exit 1)
	@test -n "$$TAILSCALE_TAILNET" || (echo "set TAILSCALE_TAILNET (use - for the key's own tailnet)"; exit 1)
	@test -f terraform/terraform.tfvars || (echo "copy terraform/terraform.tfvars.example to terraform/terraform.tfvars first"; exit 1)

init:
	$(TF) init

fmt:
	$(TF) fmt -recursive

plan: check-env
	$(TF) plan -out=tfplan

apply: check-env
	$(TF) apply tfplan
	@echo
	@echo "Router needs ~1-2 min to boot and join. Then run: make validate"

validate:
	ROUTER_PUBLIC_IP=$$($(TF) output -raw router_public_ip) \
	APP_IP=$$($(TF) output -raw app_private_ip) \
	ROUTER=$$($(TF) output -raw router_tailnet_name) \
	ADMIN_PORT=$$($(TF) output -raw admin_port) \
	bash scripts/validate.sh

destroy: check-env
	$(TF) destroy
	@echo
	@echo "Terraform doesn't remove the router from the tailnet. Delete '$$($(TF) output -raw router_tailnet_name 2>/dev/null || echo aws-subnet-router)'"
	@echo "in the admin console (Machines) so the next build gets the same name."
