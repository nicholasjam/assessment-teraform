variable "project_id" {
  description = "GCP service project ID"
  type        = string
}

variable "environment" {
  description = "Deployment environment"
  type        = string
}

variable "region" {
  description = "GCP region"
  type        = string
}

variable "vpc_connector_id" {
  description = "VPC Access Connector ID for private networking"
  type        = string
}

variable "api_service_account" {
  description = "Service account email for the API Cloud Run service"
  type        = string
}

variable "worker_service_account" {
  description = "Service account email for the worker Cloud Run service"
  type        = string
}

variable "api_image" {
  description = "Container image URI for the API service"
  type        = string
}

variable "worker_image" {
  description = "Container image URI for the worker service"
  type        = string
}

variable "api_min_instances" {
  description = "Minimum API instances"
  type        = number
}

variable "api_max_instances" {
  description = "Maximum API instances"
  type        = number
}

variable "worker_min_instances" {
  description = "Minimum worker instances"
  type        = number
}

variable "worker_max_instances" {
  description = "Maximum worker instances"
  type        = number
}

variable "db_connection_name" {
  description = "Cloud SQL connection name for Cloud SQL Auth Proxy"
  type        = string
}

variable "redis_host" {
  description = "Memorystore Redis host IP"
  type        = string
}

variable "redis_port" {
  description = "Memorystore Redis port"
  type        = number
}

variable "pubsub_topic_id" {
  description = "Pub/Sub topic ID — passed to API as env var for publish calls"
  type        = string
}

variable "db_password_secret_id" {
  description = "Secret Manager secret ID for database password"
  type        = string
}

variable "carrier_api_key_secret_id" {
  description = "Secret Manager secret ID for carrier API key"
  type        = string
}
