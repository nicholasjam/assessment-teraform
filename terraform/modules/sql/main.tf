# modules/sql/main.tf
#
# Cloud SQL PostgreSQL instance with private IP only (no public IP).
# The instance is accessible only from within the Shared VPC via the
# private services peering connection established in the networking module.
#
# Tier sizing is environment-aware: dev uses db-f1-micro to minimise cost;
# production uses db-n1-standard-4 with a read replica for query offloading.
#
# TODO: For true HA in production, consider enabling high_availability and
# adding a cross-region read replica.

resource "google_sql_database_instance" "main" {
  project             = var.project_id
  name                = "${var.environment}-messaging-db"
  database_version    = "POSTGRES_15"
  region              = var.region
  deletion_protection = var.environment == "production"

  settings {
    # Scale tier by environment
    tier = lookup({
      dev        = "db-f1-micro"
      staging    = "db-n1-standard-2"
      production = "db-n1-standard-4"
    }, var.environment, "db-f1-micro")

    availability_type = var.environment == "production" ? "REGIONAL" : "ZONAL"

    ip_configuration {
      ipv4_enabled                                  = false # No public IP
      private_network                               = var.vpc_network_self_link
      enable_private_path_for_google_cloud_services = true
    }

    backup_configuration {
      enabled                        = true
      start_time                     = "03:00" # UTC — off-peak for US customers
      point_in_time_recovery_enabled = var.environment == "production"
      transaction_log_retention_days = var.environment == "production" ? 7 : 3

      backup_retention_settings {
        retained_backups = var.environment == "production" ? 30 : 7
      }
    }

    maintenance_window {
      day          = 7 # Sunday
      hour         = 4 # 4am UTC
      update_track = "stable"
    }

    insights_config {
      query_insights_enabled  = true
      query_string_length     = 1024
      record_application_tags = true
      record_client_address   = false # Do not log client IPs
    }

    database_flags {
      name  = "log_min_duration_statement"
      value = "1000" # Log queries slower than 1s
    }

    database_flags {
      name  = "log_connections"
      value = "on"
    }
  }
}

resource "google_sql_database" "app" {
  project  = var.project_id
  instance = google_sql_database_instance.main.name
  name     = "messaging"
}

# Application user — password is stored in Secret Manager, referenced by
# Cloud Run services at startup via the db_password secret.
resource "google_sql_user" "app_user" {
  project  = var.project_id
  instance = google_sql_database_instance.main.name
  name     = "${var.environment}_app"

  # NOTE: This creates the user without a password set.
  # Set the password by updating the Secret Manager secret value and
  # running: gcloud sql users set-password ...
  # Terraform does not manage the password value to avoid storing it in state.
  password = null
}

# ── IAM for Cloud SQL ─────────────────────────────────────────────────────────
# Both the API and worker use the Cloud SQL Auth Proxy built into Cloud Run v2.
# They need the cloudsql.client role to connect.

resource "google_project_iam_member" "api_sql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${var.api_sa_email}"
}

resource "google_project_iam_member" "worker_sql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${var.worker_sa_email}"
}
