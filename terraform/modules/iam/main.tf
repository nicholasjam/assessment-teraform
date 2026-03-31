# modules/iam/main.tf
#
# Service account strategy:
#   - One SA per service. No shared identities.
#   - Each SA has only the permissions its service needs at runtime.
#   - A separate cicd-deployer SA is used by GitHub Actions; it has
#     deployment permissions but cannot read application secrets.
#   - A custom role (message-publisher) restricts Pub/Sub publish access
#     to only the topics the API service needs.
#
# See docs/adr/002-iam-strategy.md for the full rationale.

# ── Service Accounts ──────────────────────────────────────────────────────────

resource "google_service_account" "api" {
  project      = var.service_project_id
  account_id   = "${var.environment}-api-sa"
  display_name = "[${var.environment}] Public API Service"
  description  = "Runtime identity for the public-facing API Cloud Run service"
}

resource "google_service_account" "worker" {
  project      = var.service_project_id
  account_id   = "${var.environment}-worker-sa"
  display_name = "[${var.environment}] Message Processing Worker"
  description  = "Runtime identity for the private message processing worker"
}

resource "google_service_account" "cicd_deployer" {
  project      = var.service_project_id
  account_id   = "${var.environment}-cicd-deployer"
  display_name = "[${var.environment}] CI/CD Deployer"
  description  = "Used by GitHub Actions (via Workload Identity Federation) to deploy services"
}

# ── Custom Role: Message Publisher ───────────────────────────────────────────
#
# The built-in roles/pubsub.publisher grants publish access to ALL topics
# in the project. This custom role scopes publish to the exact set of
# permissions the API needs, and is bound at the resource level (per-topic),
# not the project level.

resource "google_project_iam_custom_role" "message_publisher" {
  project     = var.service_project_id
  role_id     = "${replace(var.environment, "-", "_")}_message_publisher"
  title       = "[${var.environment}] Message Publisher"
  description = "Allows publishing to Pub/Sub topics — scoped to specific topics via resource-level IAM"

  permissions = [
    "pubsub.topics.publish",
  ]
}

# ── API Service Account Bindings ──────────────────────────────────────────────
#
# The API service needs to:
#   - Publish messages to Pub/Sub (bound at topic level in pubsub module)
#   - Read/write to Cloud SQL (bound at instance level in sql module)
#   - Access Secret Manager secrets (bound at secret level in security module)
#   - Write Cloud Run request logs (implicit via roles/logging.logWriter)

resource "google_project_iam_member" "api_log_writer" {
  project = var.service_project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.api.email}"
}

resource "google_project_iam_member" "api_metric_writer" {
  project = var.service_project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.api.email}"
}

resource "google_project_iam_member" "api_trace_agent" {
  project = var.service_project_id
  role    = "roles/cloudtrace.agent"
  member  = "serviceAccount:${google_service_account.api.email}"
}

# ── Worker Service Account Bindings ───────────────────────────────────────────
#
# The worker needs to:
#   - Subscribe to and acknowledge Pub/Sub messages (bound at subscription level)
#   - Read/write to Cloud SQL
#   - Read/write to Cloud Storage (DLQ archive and MMS media)
#   - Access Secret Manager secrets
#   - Make outbound calls to carrier APIs (no GCP IAM needed — just network access)

resource "google_project_iam_member" "worker_log_writer" {
  project = var.service_project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.worker.email}"
}

resource "google_project_iam_member" "worker_metric_writer" {
  project = var.service_project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.worker.email}"
}

resource "google_project_iam_member" "worker_trace_agent" {
  project = var.service_project_id
  role    = "roles/cloudtrace.agent"
  member  = "serviceAccount:${google_service_account.worker.email}"
}

# ── CI/CD Deployer Bindings ───────────────────────────────────────────────────
#
# The deployer SA needs just enough to update Cloud Run services.
# It cannot read application secrets or access databases.

resource "google_project_iam_member" "cicd_run_developer" {
  project = var.service_project_id
  role    = "roles/run.developer"
  member  = "serviceAccount:${google_service_account.cicd_deployer.email}"
}

resource "google_project_iam_member" "cicd_artifact_writer" {
  project = var.service_project_id
  role    = "roles/artifactregistry.writer"
  member  = "serviceAccount:${google_service_account.cicd_deployer.email}"
}

# The deployer must be able to act-as the runtime service accounts in order
# to update Cloud Run service configs that reference them.
resource "google_service_account_iam_member" "cicd_act_as_api_sa" {
  service_account_id = google_service_account.api.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.cicd_deployer.email}"
}

resource "google_service_account_iam_member" "cicd_act_as_worker_sa" {
  service_account_id = google_service_account.worker.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.cicd_deployer.email}"
}

# Terraform itself (run by the CI/CD deployer) needs to read/write state
# in Cloud Storage. This binding is at the project level because state buckets
# are in separate projects; adjust if your state bucket is in this project.
resource "google_project_iam_member" "cicd_storage_admin" {
  project = var.service_project_id
  role    = "roles/storage.objectAdmin"
  member  = "serviceAccount:${google_service_account.cicd_deployer.email}"
}
