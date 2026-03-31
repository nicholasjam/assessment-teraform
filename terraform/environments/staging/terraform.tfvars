host_project_id        = "your-org-host-staging"
service_project_id     = "your-org-svc-staging"
service_project_number = "234567890123"

environment = "staging"
region      = "us-central1"
domain_name = "api-staging.example.com"

api_image    = "us-central1-docker.pkg.dev/your-org-svc-staging/messaging/api:latest"
worker_image = "us-central1-docker.pkg.dev/your-org-svc-staging/messaging/worker:latest"

containers_cidr = "10.20.0.0/20"
database_cidr   = "10.21.0.0/24"
redis_cidr      = "10.21.1.0/24"
connector_cidr  = "10.28.0.0/28"

api_min_instances    = 1
api_max_instances    = 5
worker_min_instances = 1
worker_max_instances = 10

allowed_countries    = ["US", "CA", "GB"]
rate_limit_threshold = 150

alert_notification_email = "staging-alerts@example.com"
