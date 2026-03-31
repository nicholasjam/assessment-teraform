variable "project_id" {
  type = string
}

variable "environment" {
  type = string
}

variable "region" {
  type = string
}

variable "vpc_network" {
  description = "Self-link of the VPC network for Memorystore peering"
  type        = string
}
