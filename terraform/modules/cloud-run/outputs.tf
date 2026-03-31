output "api_service_url" {
  description = "Cloud Run URL for the public API service"
  value       = google_cloud_run_v2_service.api.uri
}

output "api_service_name" {
  description = "Cloud Run service name for the public API"
  value       = google_cloud_run_v2_service.api.name
}

output "worker_service_name" {
  description = "Cloud Run service name for the message worker"
  value       = google_cloud_run_v2_service.worker.name
}
