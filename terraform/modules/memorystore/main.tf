# modules/memorystore/main.tf
#
# Redis instance for distributed rate limiting of outbound carrier API calls.
# Workers use Redis to implement a token-bucket or sliding-window counter
# per carrier, preventing a campaign spike from exceeding per-carrier rate limits.
#
# The instance is accessible only via the Shared VPC private services peering —
# no public endpoint is provisioned.

resource "google_redis_instance" "cache" {
  project        = var.project_id
  name           = "${var.environment}-rate-limiter"
  display_name   = "${var.environment} Carrier Rate Limiter"
  tier           = var.environment == "production" ? "STANDARD_HA" : "BASIC"
  memory_size_gb = var.environment == "production" ? 2 : 1
  region         = var.region

  # Bind to the Shared VPC
  authorized_network = var.vpc_network

  # Redis 7 for improved ACL support and multi-value GET/SET atomics
  redis_version = "REDIS_7_0"

  # AUTH string — clients must present this token.
  # The value is managed in Secret Manager (redis-auth secret).
  auth_enabled = true

  # TLS in transit — required for auth_enabled instances
  transit_encryption_mode = "SERVER_AUTHENTICATION"

  redis_configs = {
    # Evict least-recently-used keys when memory is full.
    # Rate-limit counters are cheap to recreate; eviction is preferable to OOM.
    maxmemory-policy = "allkeys-lru"

    # Notify expired keys — useful if workers want to react to expiring counters
    notify-keyspace-events = "Ex"
  }

  labels = {
    environment = var.environment
    purpose     = "rate-limiting"
    managed-by  = "terraform"
  }

  # TODO: For production, consider enabling persistence (RDB snapshots) if
  # you want rate-limit state to survive instance restarts. For pure rate
  # limiting, losing state on restart is typically acceptable.
}
