variable "service_project_id" {
  description = "GCP project ID where service accounts are created"
  type        = string
}

variable "host_project_id" {
  description = "GCP host project ID (for any host-level IAM bindings)"
  type        = string
}

variable "environment" {
  description = "Deployment environment"
  type        = string
}
