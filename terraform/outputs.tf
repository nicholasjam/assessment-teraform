output "load_balancer_ip" {
  description = "External IP of the HTTPS load balancer — use this for your DNS A record"
  value       = module.load_balancer.external_ip
}

output "api_cloud_run_url" {
  description = "Direct Cloud Run URL for the public API service"
  value       = module.cloud_run.api_service_url
}

output "vpc_network_id" {
  description = "Shared VPC network resource ID"
  value       = module.networking.vpc_network_id
}

output "pubsub_message_topic" {
  description = "Pub/Sub topic ID for inbound message ingestion"
  value       = module.pubsub.message_topic_id
}

output "pubsub_dlq_topic" {
  description = "Pub/Sub dead-letter topic ID"
  value       = module.pubsub.dlq_topic_id
}

output "sql_connection_name" {
  description = "Cloud SQL connection name — use in Cloud Run env var CLOUD_SQL_CONNECTION_NAME"
  value       = module.sql.connection_name
  sensitive   = true
}

output "redis_host" {
  description = "Memorystore Redis host IP"
  value       = module.memorystore.redis_host
  sensitive   = true
}

output "api_service_account" {
  description = "Service account email for the public API Cloud Run service"
  value       = module.iam.api_service_account_email
}

output "worker_service_account" {
  description = "Service account email for the message processing worker"
  value       = module.iam.worker_service_account_email
}
