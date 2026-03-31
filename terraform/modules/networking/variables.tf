variable "host_project_id" {
  description = "GCP project ID for the Shared VPC host project"
  type        = string
}

variable "service_project_id" {
  description = "GCP project ID for the service project"
  type        = string
}

variable "service_project_number" {
  description = "Numeric GCP project number for the service project"
  type        = string
}

variable "environment" {
  description = "Deployment environment (used in resource naming)"
  type        = string
}

variable "region" {
  description = "GCP region"
  type        = string
}

variable "containers_cidr" {
  description = "CIDR for the containers subnet"
  type        = string
}

variable "database_cidr" {
  description = "CIDR for the private database subnet"
  type        = string
}

variable "redis_cidr" {
  description = "CIDR for the Redis subnet"
  type        = string
}

variable "connector_cidr" {
  description = "CIDR for the VPC Access Connector (/28)"
  type        = string
}
