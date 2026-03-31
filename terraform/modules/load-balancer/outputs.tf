output "external_ip" {
  description = "External IP address of the HTTPS load balancer — point your DNS A record here"
  value       = google_compute_global_address.lb_ip.address
}

output "backend_service_id" {
  description = "Backend service resource ID"
  value       = google_compute_backend_service.api.id
}
