# modules/cloud-run/main.tf
#
# Two Cloud Run services:
#   api     — public-facing, HTTPS, receives inbound campaign and message requests.
#             Ingress is set to "LOAD_BALANCER" so direct Cloud Run URLs are
#             blocked; all traffic must flow through the LB and Cloud Armor.
#   worker  — private, pull subscription consumer. Ingress is "INTERNAL_AND_CLOUD_LOAD_BALANCING"
#             but no external LB is attached, making it effectively internal-only.
#             Pub/Sub push delivers over the VPC connector.
#
# Both services connect to the VPC via the connector to reach Cloud SQL and
# Memorystore without traversing the public internet.

# ── Public API Service ────────────────────────────────────────────────────────

resource "google_cloud_run_v2_service" "api" {
  project  = var.project_id
  name     = "${var.environment}-api"
  location = var.region

  # LOAD_BALANCER ingress means the Cloud Run URL itself returns 403.
  # All traffic must come through the HTTPS load balancer, which enforces
  # Cloud Armor policies (rate limiting, geo-restriction, WAF rules).
  ingress = "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"

  template {
    service_account = var.api_service_account

    scaling {
      min_instance_count = var.api_min_instances
      max_instance_count = var.api_max_instances
    }

    # VPC connector routes private traffic to Cloud SQL and Redis.
    # ALL_TRAFFIC ensures outbound requests (e.g. carrier APIs) also go through
    # the VPC and out via Cloud NAT rather than the default internet path,
    # giving us stable egress IPs.
    vpc_access {
      connector = var.vpc_connector_id
      egress    = "ALL_TRAFFIC"
    }

    containers {
      image = var.api_image

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          cpu    = "1000m"
          memory = "512Mi"
        }
        # CPU is only allocated during request processing.
        # Set to false in production if you have background goroutines/timers.
        cpu_idle = true
      }

      # ── Non-sensitive environment variables ─────────────────────────────────

      env {
        name  = "NODE_ENV"
        value = var.environment == "production" ? "production" : "development"
      }

      env {
        name  = "PUBSUB_TOPIC_ID"
        value = var.pubsub_topic_id
      }

      env {
        name  = "REDIS_HOST"
        value = var.redis_host
      }

      env {
        name  = "REDIS_PORT"
        value = tostring(var.redis_port)
      }

      env {
        name  = "CLOUD_SQL_CONNECTION_NAME"
        value = var.db_connection_name
      }

      # ── Secrets from Secret Manager ─────────────────────────────────────────
      # Cloud Run fetches the secret value at startup; it is never stored in
      # the service config or Terraform state.

      env {
        name = "DB_PASSWORD"
        value_source {
          secret_key_ref {
            secret  = var.db_password_secret_id
            version = "latest"
          }
        }
      }

      # ── Liveness / startup probes ────────────────────────────────────────────

      startup_probe {
        http_get {
          path = "/healthz"
          port = 8080
        }
        initial_delay_seconds = 5
        period_seconds        = 5
        failure_threshold     = 10
        timeout_seconds       = 3
      }

      liveness_probe {
        http_get {
          path = "/healthz"
          port = 8080
        }
        period_seconds    = 30
        failure_threshold = 3
        timeout_seconds   = 5
      }
    }

    # Attach to Cloud SQL via unix socket (Cloud SQL Auth Proxy built into Cloud Run v2)
    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [var.db_connection_name]
      }
    }

    # Spread instances across zones to survive a single-zone failure
    max_instance_request_concurrency = 80

    annotations = {
      "autoscaling.knative.dev/minScale" = tostring(var.api_min_instances)
      "autoscaling.knative.dev/maxScale" = tostring(var.api_max_instances)
    }
  }

  lifecycle {
    # Image tag is updated by CI/CD; prevent Terraform from reverting it.
    ignore_changes = [
      template[0].containers[0].image,
    ]
  }
}

# ── Worker Service ────────────────────────────────────────────────────────────

resource "google_cloud_run_v2_service" "worker" {
  project  = var.project_id
  name     = "${var.environment}-worker"
  location = var.region

  # Internal-only — no external ingress. Pub/Sub push messages arrive via
  # the VPC connector; no public URL is needed or exposed.
  ingress = "INGRESS_TRAFFIC_INTERNAL_ONLY"

  template {
    service_account = var.worker_service_account

    scaling {
      min_instance_count = var.worker_min_instances
      max_instance_count = var.worker_max_instances
    }

    vpc_access {
      connector = var.vpc_connector_id
      egress    = "ALL_TRAFFIC"
    }

    containers {
      image = var.worker_image

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          # Workers do heavier processing (formatting, routing, delivery tracking)
          cpu    = "2000m"
          memory = "1Gi"
        }
        # Keep CPU allocated between requests — workers maintain connection pools
        # to SQL and Redis; evicting them on idle causes latency spikes.
        cpu_idle = false
      }

      env {
        name  = "NODE_ENV"
        value = var.environment == "production" ? "production" : "development"
      }

      env {
        name  = "REDIS_HOST"
        value = var.redis_host
      }

      env {
        name  = "REDIS_PORT"
        value = tostring(var.redis_port)
      }

      env {
        name  = "CLOUD_SQL_CONNECTION_NAME"
        value = var.db_connection_name
      }

      env {
        name = "DB_PASSWORD"
        value_source {
          secret_key_ref {
            secret  = var.db_password_secret_id
            version = "latest"
          }
        }
      }

      env {
        name = "CARRIER_API_KEY"
        value_source {
          secret_key_ref {
            secret  = var.carrier_api_key_secret_id
            version = "latest"
          }
        }
      }

      startup_probe {
        http_get {
          path = "/healthz"
          port = 8080
        }
        initial_delay_seconds = 10
        period_seconds        = 5
        failure_threshold     = 12
        timeout_seconds       = 3
      }
    }

    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [var.db_connection_name]
      }
    }

    # Worker processes one Pub/Sub message at a time per instance to avoid
    # out-of-order carrier API calls and simplify retry logic.
    max_instance_request_concurrency = 1
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
    ]
  }
}

# ── IAM: who can invoke the services ─────────────────────────────────────────

# API service: allow the load balancer to invoke (unauthenticated public access
# is gated by Cloud Armor at the LB; the Cloud Run service itself is LB-only).
resource "google_cloud_run_v2_service_iam_member" "api_public_invoker" {
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.api.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# Worker: only the Pub/Sub service account can invoke it.
# Pub/Sub uses a Google-managed SA for push delivery; bind it here.
resource "google_cloud_run_v2_service_iam_member" "worker_pubsub_invoker" {
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.worker.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:service-${data.google_project.service_project.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
}

data "google_project" "service_project" {
  project_id = var.project_id
}
