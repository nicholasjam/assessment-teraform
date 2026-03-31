output "api_service_account_email" {
  description = "Service account email for the public API Cloud Run service"
  value       = google_service_account.api.email
}

output "worker_service_account_email" {
  description = "Service account email for the message processing worker"
  value       = google_service_account.worker.email
}

output "cicd_deployer_service_account_email" {
  description = "Service account email used by CI/CD to deploy Cloud Run services"
  value       = google_service_account.cicd_deployer.email
}
