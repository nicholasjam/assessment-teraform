output "redis_host" {
  description = "Memorystore Redis instance host IP"
  value       = google_redis_instance.cache.host
  sensitive   = true
}

output "redis_port" {
  description = "Memorystore Redis instance port"
  value       = google_redis_instance.cache.port
}
