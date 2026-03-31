output "message_topic_id" {
  description = "Pub/Sub topic ID for inbound message processing"
  value       = google_pubsub_topic.messages.id
}

output "worker_subscription_id" {
  description = "Pub/Sub pull subscription ID consumed by the worker"
  value       = google_pubsub_subscription.worker_pull.id
}

output "dlq_topic_id" {
  description = "Pub/Sub dead-letter topic ID"
  value       = google_pubsub_topic.dlq.id
}

output "dlq_subscription_id" {
  description = "Pub/Sub dead-letter subscription ID (messages exported to GCS)"
  value       = google_pubsub_subscription.dlq_gcs_export.id
}
