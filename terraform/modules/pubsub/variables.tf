variable "project_id" {
  description = "GCP service project ID"
  type        = string
}

variable "environment" {
  description = "Deployment environment"
  type        = string
}

variable "worker_sa_email" {
  description = "Worker service account email — granted subscriber access"
  type        = string
}

variable "api_sa_email" {
  description = "API service account email — granted publisher access"
  type        = string
}

variable "dlq_bucket_name" {
  description = "GCS bucket name for DLQ message archiving"
  type        = string
}
