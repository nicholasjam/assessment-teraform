variable "project_id" {
  description = "GCP service project ID"
  type        = string
}

variable "environment" {
  description = "Deployment environment"
  type        = string
}

variable "domain_name" {
  description = "Domain name for the managed SSL certificate"
  type        = string
}

variable "allowed_countries" {
  description = "ISO 3166-1 alpha-2 country codes to allow via Cloud Armor geo-restriction"
  type        = list(string)
}

variable "rate_limit_threshold" {
  description = "Max requests per minute per IP before Cloud Armor rate-limits"
  type        = number
}

variable "api_sa_email" {
  description = "API service account email — granted access to relevant secrets"
  type        = string
}

variable "worker_sa_email" {
  description = "Worker service account email — granted access to relevant secrets"
  type        = string
}
