# Backend configuration for the dev environment.
# Usage:
#   terraform -chdir=../../ init -backend-config=environments/dev/backend.tf
#   terraform -chdir=../../ apply -var-file=environments/dev/terraform.tfvars

bucket = "your-org-terraform-state-dev"
prefix = "messaging-platform/dev"
