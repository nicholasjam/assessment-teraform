# modules/networking/main.tf
#
# Shared VPC design:
#   - Host project owns the network and subnets.
#   - Service project owns the workloads (Cloud Run, Pub/Sub, SQL).
#   - Three subnets: containers (Cloud Run VPC connector), database, redis.
#   - Cloud NAT provides outbound internet access for private workers
#     (carrier API calls) without assigning public IPs.
#   - Firewall rules follow least-privilege: everything is denied by default;
#     only specific traffic patterns are explicitly allowed.

# ── Shared VPC host/service project association ───────────────────────────────

resource "google_compute_shared_vpc_host_project" "host" {
  project = var.host_project_id
}

resource "google_compute_shared_vpc_service_project" "service" {
  host_project    = var.host_project_id
  service_project = var.service_project_id

  depends_on = [google_compute_shared_vpc_host_project.host]
}

# ── VPC Network ───────────────────────────────────────────────────────────────

resource "google_compute_network" "shared_vpc" {
  project                 = var.host_project_id
  name                    = "${var.environment}-shared-vpc"
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"
  description             = "Shared VPC for the ${var.environment} messaging platform"
}

# ── Subnets ───────────────────────────────────────────────────────────────────

# Subnet for Cloud Run VPC connector — all containerised workloads egress here.
resource "google_compute_subnetwork" "containers" {
  project                  = var.host_project_id
  network                  = google_compute_network.shared_vpc.id
  name                     = "${var.environment}-containers"
  ip_cidr_range            = var.containers_cidr
  region                   = var.region
  private_ip_google_access = true # Reach Google APIs without public IPs

  log_config {
    aggregation_interval = "INTERVAL_5_SEC"
    flow_sampling        = 0.5
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

# Subnet for Cloud SQL private IP. Kept separate so SQL firewall rules
# can target it explicitly without widening container access.
resource "google_compute_subnetwork" "database" {
  project                  = var.host_project_id
  network                  = google_compute_network.shared_vpc.id
  name                     = "${var.environment}-database"
  ip_cidr_range            = var.database_cidr
  region                   = var.region
  private_ip_google_access = true
}

# Subnet for Memorystore Redis. Separate from the database subnet so
# Redis access can be firewalled independently.
resource "google_compute_subnetwork" "redis" {
  project                  = var.host_project_id
  network                  = google_compute_network.shared_vpc.id
  name                     = "${var.environment}-redis"
  ip_cidr_range            = var.redis_cidr
  region                   = var.region
  private_ip_google_access = true
}

# ── Private Services Access (Cloud SQL + Memorystore peering) ─────────────────

resource "google_compute_global_address" "private_services_range" {
  project       = var.host_project_id
  name          = "${var.environment}-private-svc-range"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 16
  network       = google_compute_network.shared_vpc.id
}

resource "google_service_networking_connection" "private_services" {
  network                 = google_compute_network.shared_vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_services_range.name]

  depends_on = [google_compute_global_address.private_services_range]
}

# ── VPC Access Connector ──────────────────────────────────────────────────────
#
# Cloud Run services use this connector to reach VPC resources (SQL, Redis).
# The connector /28 CIDR must not overlap with any existing subnet.

resource "google_vpc_access_connector" "connector" {
  project       = var.service_project_id
  name          = "${var.environment}-connector"
  region        = var.region
  network       = google_compute_network.shared_vpc.self_link
  ip_cidr_range = var.connector_cidr

  # Scale with traffic; higher floor in production to reduce cold-start latency
  min_instances = var.environment == "production" ? 3 : 2
  max_instances = var.environment == "production" ? 10 : 3
  machine_type  = var.environment == "production" ? "e2-standard-4" : "e2-micro"

  depends_on = [google_compute_network.shared_vpc]
}

# ── Cloud NAT ─────────────────────────────────────────────────────────────────
#
# Worker services make outbound calls to carrier APIs. Cloud NAT provides
# stable egress IPs (required by some carriers for allow-listing) without
# assigning public IPs to individual instances.

resource "google_compute_router" "nat_router" {
  project = var.host_project_id
  name    = "${var.environment}-nat-router"
  network = google_compute_network.shared_vpc.id
  region  = var.region
}

resource "google_compute_router_nat" "nat" {
  project = var.host_project_id
  name    = "${var.environment}-nat"
  router  = google_compute_router.nat_router.name
  region  = var.region

  nat_ip_allocate_option = "AUTO_ONLY"

  # Scope NAT to the containers subnet only — database and redis subnets
  # have no legitimate reason to initiate outbound internet connections.
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  subnetwork {
    name                    = google_compute_subnetwork.containers.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# ── Shared VPC subnet IAM — grant service project access ─────────────────────

# GCP's Cloud Services agent for the service project must be a networkUser
# on subnets it needs to create resources in.
resource "google_compute_subnetwork_iam_member" "containers_cloud_services" {
  project    = var.host_project_id
  region     = var.region
  subnetwork = google_compute_subnetwork.containers.name
  role       = "roles/compute.networkUser"
  member     = "serviceAccount:${var.service_project_number}@cloudservices.gserviceaccount.com"
}

# The Serverless robot SA needs networkUser to attach Cloud Run to the VPC connector.
resource "google_compute_subnetwork_iam_member" "containers_serverless_robot" {
  project    = var.host_project_id
  region     = var.region
  subnetwork = google_compute_subnetwork.containers.name
  role       = "roles/compute.networkUser"
  member     = "serviceAccount:service-${var.service_project_number}@serverless-robot-prod.iam.gserviceaccount.com"
}

# ── Firewall Rules ────────────────────────────────────────────────────────────
#
# Strategy: implicit-deny everything, then open only what each tier needs.
# Rules are named with priority so intent is clear in logs.

# Allow GCP load balancer health checks and proxied traffic to reach API services.
# GCP LB health check source ranges are well-known and documented.
resource "google_compute_firewall" "allow_lb_to_api" {
  project     = var.host_project_id
  name        = "${var.environment}-allow-lb-to-api"
  network     = google_compute_network.shared_vpc.id
  description = "Load balancer health checks and traffic to public API Cloud Run services"
  direction   = "INGRESS"
  priority    = 900

  allow {
    protocol = "tcp"
    ports    = ["8080"]
  }

  source_ranges = ["130.211.0.0/22", "35.191.0.0/16"]
  target_tags   = ["api-service"]
}

# Allow Pub/Sub push delivery to private worker.
# Pub/Sub delivers from Google's internal ranges when using push subscriptions.
resource "google_compute_firewall" "allow_pubsub_to_worker" {
  project     = var.host_project_id
  name        = "${var.environment}-allow-pubsub-worker"
  network     = google_compute_network.shared_vpc.id
  description = "Allow Pub/Sub push notifications to reach private worker"
  direction   = "INGRESS"
  priority    = 900

  allow {
    protocol = "tcp"
    ports    = ["8080"]
  }

  source_ranges = ["35.191.0.0/16", "130.211.0.0/22"]
  target_tags   = ["worker-service"]
}

# Allow VPC connector traffic to reach internal services (Redis port 6379, PostgreSQL 5432).
resource "google_compute_firewall" "allow_connector_to_internal" {
  project     = var.host_project_id
  name        = "${var.environment}-allow-connector-internal"
  network     = google_compute_network.shared_vpc.id
  description = "Allow VPC connector to reach Redis and Cloud SQL"
  direction   = "INGRESS"
  priority    = 900

  allow {
    protocol = "tcp"
    ports    = ["5432", "6379"]
  }

  source_ranges = [var.connector_cidr]
  target_tags   = ["internal-service"]
}

# Deny all other inbound traffic. Explicit rule documents intent in audit logs.
resource "google_compute_firewall" "deny_all_ingress" {
  project     = var.host_project_id
  name        = "${var.environment}-deny-all-ingress"
  network     = google_compute_network.shared_vpc.id
  description = "Default deny — any traffic not matched by a higher-priority allow rule is dropped"
  direction   = "INGRESS"
  priority    = 65534

  deny {
    protocol = "all"
  }

  source_ranges = ["0.0.0.0/0"]
}
