output "cloud_armor_policy_id" {
  description = "Cloud Armor security policy self-link — attached to the load balancer backend"
  value       = google_compute_security_policy.api_policy.self_link
}

output "ssl_certificate_id" {
  description = "Managed SSL certificate self-link"
  value       = google_compute_managed_ssl_certificate.api_cert.self_link
}

output "db_password_secret_id" {
  description = "Secret Manager secret ID for the database password"
  value       = google_secret_manager_secret.db_password.secret_id
}

output "carrier_api_key_secret_id" {
  description = "Secret Manager secret ID for the carrier API key"
  value       = google_secret_manager_secret.carrier_api_key.secret_id
}

output "dlq_bucket_name" {
  description = "GCS bucket name for dead-letter message archives"
  value       = google_storage_bucket.dlq_archive.name
}

output "media_bucket_name" {
  description = "GCS bucket name for MMS media attachments"
  value       = google_storage_bucket.mms_media.name
}
