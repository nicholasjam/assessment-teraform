variable "project_id" {
  type = string
}

variable "environment" {
  type = string
}

variable "domain_name" {
  description = "Domain name — must match the SSL certificate"
  type        = string
}

variable "api_cloud_run_url" {
  description = "Cloud Run service URL for the API (used as NEG backend)"
  type        = string
}

variable "security_policy_id" {
  description = "Cloud Armor security policy self-link to attach to the backend service"
  type        = string
}

variable "ssl_certificate_id" {
  description = "Managed SSL certificate self-link"
  type        = string
}
