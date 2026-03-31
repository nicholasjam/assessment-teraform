# Dev environment variable values.
# These override root module defaults for the development environment.

host_project_id        = "your-org-host-dev"
service_project_id     = "your-org-svc-dev"
service_project_number = "123456789012"

environment = "dev"
region      = "us-central1"
domain_name = "api-dev.example.com"

# Images — replaced by CI/CD on each deploy
api_image    = "us-central1-docker.pkg.dev/your-org-svc-dev/messaging/api:latest"
worker_image = "us-central1-docker.pkg.dev/your-org-svc-dev/messaging/worker:latest"

# Networking — dev uses smaller CIDRs; no conflict with staging/prod
containers_cidr = "10.10.0.0/20"
database_cidr   = "10.11.0.0/24"
redis_cidr      = "10.11.1.0/24"
connector_cidr  = "10.18.0.0/28"

# Scaling — minimal footprint in dev to reduce cost
api_min_instances    = 0  # scale to zero in dev
api_max_instances    = 3
worker_min_instances = 0
worker_max_instances = 3

# Security — relaxed geo-restriction in dev for developer access
allowed_countries    = ["US", "CA", "GB", "DE", "AU"]
rate_limit_threshold = 300

# Monitoring
alert_notification_email = "dev-alerts@example.com"
