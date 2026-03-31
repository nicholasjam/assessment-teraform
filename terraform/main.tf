# terraform/main.tf — Root orchestration module.
#
# This file wires together all infrastructure modules. It is not deployed
# directly; instead, each environment in environments/{env}/ provides a
# backend config and tfvars, then runs:
#
#   terraform -chdir=terraform init \
#     -backend-config=environments/dev/backend.tf
#   terraform -chdir=terraform apply \
#     -var-file=environments/dev/terraform.tfvars

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.5"
    }
  }

  # Partial backend — bucket/prefix supplied per-environment via -backend-config
  backend "gcs" {}
}

provider "google" {
  project = var.service_project_id
  region  = var.region
}

provider "google-beta" {
  project = var.service_project_id
  region  = var.region
}

# ── IAM (created first — downstream modules reference service account emails) ──

module "iam" {
  source = "./modules/iam"

  service_project_id = var.service_project_id
  host_project_id    = var.host_project_id
  environment        = var.environment
}

# ── Networking ─────────────────────────────────────────────────────────────────

module "networking" {
  source = "./modules/networking"

  host_project_id        = var.host_project_id
  service_project_id     = var.service_project_id
  service_project_number = var.service_project_number
  environment            = var.environment
  region                 = var.region
  containers_cidr        = var.containers_cidr
  database_cidr          = var.database_cidr
  redis_cidr             = var.redis_cidr
  connector_cidr         = var.connector_cidr

  depends_on = [module.iam]
}

# ── Security: Cloud Armor, Secret Manager secrets, SSL cert, GCS DLQ bucket ───

module "security" {
  source = "./modules/security"

  project_id            = var.service_project_id
  environment           = var.environment
  domain_name           = var.domain_name
  allowed_countries     = var.allowed_countries
  rate_limit_threshold  = var.rate_limit_threshold
  api_sa_email          = module.iam.api_service_account_email
  worker_sa_email       = module.iam.worker_service_account_email
}

# ── Cloud SQL ──────────────────────────────────────────────────────────────────

module "sql" {
  source = "./modules/sql"

  project_id            = var.service_project_id
  environment           = var.environment
  region                = var.region
  vpc_network_self_link = module.networking.vpc_network_self_link
  api_sa_email          = module.iam.api_service_account_email
  worker_sa_email       = module.iam.worker_service_account_email
  db_password_secret_id = module.security.db_password_secret_id

  depends_on = [module.networking, module.security]
}

# ── Memorystore (Redis) ────────────────────────────────────────────────────────

module "memorystore" {
  source = "./modules/memorystore"

  project_id  = var.service_project_id
  environment = var.environment
  region      = var.region
  vpc_network = module.networking.vpc_network_self_link

  depends_on = [module.networking]
}

# ── Pub/Sub ────────────────────────────────────────────────────────────────────

module "pubsub" {
  source = "./modules/pubsub"

  project_id      = var.service_project_id
  environment     = var.environment
  worker_sa_email = module.iam.worker_service_account_email
  api_sa_email    = module.iam.api_service_account_email
  dlq_bucket_name = module.security.dlq_bucket_name
}

# ── Cloud Run ──────────────────────────────────────────────────────────────────

module "cloud_run" {
  source = "./modules/cloud-run"

  project_id                = var.service_project_id
  environment               = var.environment
  region                    = var.region
  vpc_connector_id          = module.networking.vpc_connector_id
  api_service_account       = module.iam.api_service_account_email
  worker_service_account    = module.iam.worker_service_account_email
  api_image                 = var.api_image
  worker_image              = var.worker_image
  api_min_instances         = var.api_min_instances
  api_max_instances         = var.api_max_instances
  worker_min_instances      = var.worker_min_instances
  worker_max_instances      = var.worker_max_instances
  db_connection_name        = module.sql.connection_name
  redis_host                = module.memorystore.redis_host
  redis_port                = module.memorystore.redis_port
  pubsub_topic_id           = module.pubsub.message_topic_id
  db_password_secret_id     = module.security.db_password_secret_id
  carrier_api_key_secret_id = module.security.carrier_api_key_secret_id

  depends_on = [
    module.networking,
    module.iam,
    module.sql,
    module.memorystore,
    module.pubsub,
    module.security,
  ]
}

# ── Load Balancer ──────────────────────────────────────────────────────────────

module "load_balancer" {
  source = "./modules/load-balancer"

  project_id         = var.service_project_id
  environment        = var.environment
  domain_name        = var.domain_name
  api_cloud_run_url  = module.cloud_run.api_service_url
  security_policy_id = module.security.cloud_armor_policy_id
  ssl_certificate_id = module.security.ssl_certificate_id

  depends_on = [module.cloud_run, module.security]
}

# ── Monitoring ─────────────────────────────────────────────────────────────────

module "monitoring" {
  source = "./modules/monitoring"

  project_id               = var.service_project_id
  environment              = var.environment
  api_service_name         = module.cloud_run.api_service_name
  worker_service_name      = module.cloud_run.worker_service_name
  pubsub_subscription_id   = module.pubsub.worker_subscription_id
  alert_notification_email = var.alert_notification_email

  depends_on = [module.cloud_run, module.pubsub]
}
