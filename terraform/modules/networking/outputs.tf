output "vpc_network_id" {
  description = "Shared VPC network resource ID"
  value       = google_compute_network.shared_vpc.id
}

output "vpc_network_self_link" {
  description = "Shared VPC network self-link (used by Cloud SQL, Memorystore)"
  value       = google_compute_network.shared_vpc.self_link
}

output "containers_subnet_id" {
  description = "Resource ID of the containers subnet"
  value       = google_compute_subnetwork.containers.id
}

output "database_subnet_id" {
  description = "Resource ID of the database subnet"
  value       = google_compute_subnetwork.database.id
}

output "vpc_connector_id" {
  description = "VPC Access Connector ID — passed to Cloud Run services"
  value       = google_vpc_access_connector.connector.id
}
