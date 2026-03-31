host_project_id        = "your-org-host-prod"
service_project_id     = "your-org-svc-prod"
service_project_number = "345678901234"

environment = "production"
region      = "us-central1"
domain_name = "api.example.com"

# Production images are pinned to a specific digest by the CD pipeline,
# never 'latest'. The placeholder below is replaced at deploy time.
api_image    = "us-central1-docker.pkg.dev/your-org-svc-prod/messaging/api:REPLACE_AT_DEPLOY"
worker_image = "us-central1-docker.pkg.dev/your-org-svc-prod/messaging/worker:REPLACE_AT_DEPLOY"

containers_cidr = "10.30.0.0/20"
database_cidr   = "10.31.0.0/24"
redis_cidr      = "10.31.1.0/24"
connector_cidr  = "10.38.0.0/28"

# Production scaling — higher floor to absorb campaign spikes without cold starts
api_min_instances    = 3
api_max_instances    = 50
worker_min_instances = 3
worker_max_instances = 100

allowed_countries    = ["US", "CA", "GB"]
rate_limit_threshold = 100

alert_notification_email = "oncall@example.com"
