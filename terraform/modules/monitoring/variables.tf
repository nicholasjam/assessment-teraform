variable "project_id" {
  type = string
}

variable "environment" {
  type = string
}

variable "api_service_name" {
  description = "Cloud Run service name for the public API"
  type        = string
}

variable "worker_service_name" {
  description = "Cloud Run service name for the message worker"
  type        = string
}

variable "pubsub_subscription_id" {
  description = "Pub/Sub worker subscription ID for DLQ monitoring"
  type        = string
}

variable "alert_notification_email" {
  description = "Email address for alert notifications (empty string to skip)"
  type        = string
  default     = ""
}
