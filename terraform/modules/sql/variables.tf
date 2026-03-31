variable "project_id" {
  type = string
}

variable "environment" {
  type = string
}

variable "region" {
  type = string
}

variable "vpc_network_self_link" {
  description = "Self-link of the shared VPC network for private IP"
  type        = string
}

variable "api_sa_email" {
  type = string
}

variable "worker_sa_email" {
  type = string
}

variable "db_password_secret_id" {
  description = "Secret Manager secret ID — used to construct the secret resource name for IAM (not the value)"
  type        = string
}
