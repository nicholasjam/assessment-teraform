# Root module variables.
# Each environment provides values via terraform.tfvars; see environments/{env}/.

variable "host_project_id" {
  description = "GCP project ID for the Shared VPC host project"
  type        = string
}

variable "service_project_id" {
  description = "GCP project ID where workloads (Cloud Run, Pub/Sub, SQL) are deployed"
  type        = string
}

variable "service_project_number" {
  description = "Numeric GCP project number for the service project (used in service account email construction)"
  type        = string
}

variable "environment" {
  description = "Deployment environment: dev, staging, or production"
  type        = string
  validation {
    condition     = contains(["dev", "staging", "production"], var.environment)
    error_message = "Environment must be one of: dev, staging, production."
  }
}

variable "region" {
  description = "Primary GCP region for all resources"
  type        = string
  default     = "us-central1"
}

variable "domain_name" {
  description = "Public domain name for the API (e.g. api.example.com) — used for SSL certificate"
  type        = string
}

variable "api_image" {
  description = "Fully-qualified container image URI for the public API service"
  type        = string
}

variable "worker_image" {
  description = "Fully-qualified container image URI for the message processing worker"
  type        = string
}

# ── Networking ─────────────────────────────────────────────────────────────────

variable "containers_cidr" {
  description = "CIDR for the containers subnet (used by VPC Access Connector)"
  type        = string
  default     = "10.0.0.0/20"
}

variable "database_cidr" {
  description = "CIDR for the private database subnet"
  type        = string
  default     = "10.1.0.0/24"
}

variable "redis_cidr" {
  description = "CIDR for the Redis/Memorystore subnet"
  type        = string
  default     = "10.1.1.0/24"
}

variable "connector_cidr" {
  description = "CIDR for the VPC Access Connector — must be an unused /28"
  type        = string
  default     = "10.8.0.0/28"
}

# ── Autoscaling ────────────────────────────────────────────────────────────────

variable "api_min_instances" {
  description = "Minimum Cloud Run instances for the public API"
  type        = number
  default     = 1
}

variable "api_max_instances" {
  description = "Maximum Cloud Run instances for the public API"
  type        = number
  default     = 10
}

variable "worker_min_instances" {
  description = "Minimum Cloud Run instances for the message worker"
  type        = number
  default     = 1
}

variable "worker_max_instances" {
  description = "Maximum Cloud Run instances for the message worker — set conservatively to control carrier API blast radius"
  type        = number
  default     = 20
}

# ── Security / Cloud Armor ─────────────────────────────────────────────────────

variable "allowed_countries" {
  description = "ISO 3166-1 alpha-2 country codes permitted by Cloud Armor geo-restriction rule"
  type        = list(string)
  default     = ["US", "CA", "GB"]
}

variable "rate_limit_threshold" {
  description = "Max requests per minute per client IP before Cloud Armor rate-limits"
  type        = number
  default     = 100
}

# ── Monitoring ─────────────────────────────────────────────────────────────────

variable "alert_notification_email" {
  description = "Email address to receive monitoring alert notifications (leave empty to skip channel creation)"
  type        = string
  default     = ""
}
