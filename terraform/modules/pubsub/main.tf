# modules/pubsub/main.tf
#
# Message flow:
#   Publisher (API) → messages topic → worker-pull subscription → Worker
#
# Failure path:
#   If the worker fails to ack a message after max_delivery_attempts,
#   Pub/Sub forwards it to the DLQ topic → dlq-gcs-export subscription
#   writes it to GCS for inspection and replay.
#
# IAM is scoped to individual topics/subscriptions, not the project,
# so a compromised service can only access its own queue.

# ── Main Message Topic ────────────────────────────────────────────────────────

resource "google_pubsub_topic" "messages" {
  project = var.project_id
  name    = "${var.environment}-messages"

  # Retain undelivered messages for 7 days. This gives the team time to
  # investigate and replay from the topic rather than the DLQ bucket.
  message_retention_duration = "604800s"

  labels = {
    environment = var.environment
    managed-by  = "terraform"
  }
}

# ── Dead-Letter Topic ─────────────────────────────────────────────────────────

resource "google_pubsub_topic" "dlq" {
  project = var.project_id
  name    = "${var.environment}-messages-dlq"

  message_retention_duration = "604800s"

  labels = {
    environment = var.environment
    managed-by  = "terraform"
  }
}

# ── Worker Pull Subscription ──────────────────────────────────────────────────

resource "google_pubsub_subscription" "worker_pull" {
  project = var.project_id
  name    = "${var.environment}-worker-pull"
  topic   = google_pubsub_topic.messages.id

  # 5-minute ack deadline. Workers make carrier API calls which can be slow.
  # If a worker dies mid-processing, the message re-delivers after this window.
  ack_deadline_seconds = 300

  # Hold unacked messages for 7 days before expiry — matches topic retention.
  message_retention_duration = "604800s"

  # Don't expire the subscription even if there are no active consumers
  # (e.g. during a deployment outage).
  expiration_policy {
    ttl = ""
  }

  retry_policy {
    # Exponential backoff: start at 10s, cap at 600s (10 min).
    # Prevents a transient carrier outage from hammering the API.
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.dlq.id
    max_delivery_attempts = 5
  }

  labels = {
    environment = var.environment
  }

  depends_on = [
    google_pubsub_topic.messages,
    google_pubsub_topic.dlq,
  ]
}

# ── DLQ → GCS Export Subscription ────────────────────────────────────────────
#
# A Cloud Storage subscription on the DLQ topic writes every dead-lettered
# message as a newline-delimited JSON file in the archive bucket.
# This provides:
#   1. Durable audit trail for compliance
#   2. Replayable corpus for debugging
#   3. Alert trigger: bucket object count crossing a threshold fires an alert

resource "google_pubsub_subscription" "dlq_gcs_export" {
  project = var.project_id
  name    = "${var.environment}-dlq-gcs-export"
  topic   = google_pubsub_topic.dlq.id

  cloud_storage_config {
    bucket = var.dlq_bucket_name

    filename_prefix = "${var.environment}/dlq/"
    filename_suffix = ".json"

    # Flush to GCS every 5 minutes or when batch reaches 10MB
    max_duration = "300s"
    max_bytes    = 10485760

    avro_config {
      write_metadata = true
    }
  }

  expiration_policy {
    ttl = ""
  }

  depends_on = [google_pubsub_topic.dlq]
}

# ── IAM Bindings ──────────────────────────────────────────────────────────────

# API service account: publish to the main messages topic only.
# Uses the custom message_publisher role (defined in iam module) to restrict
# permissions to pubsub.topics.publish — no subscribe, no admin.
resource "google_pubsub_topic_iam_member" "api_publisher" {
  project = var.project_id
  topic   = google_pubsub_topic.messages.name
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${var.api_sa_email}"
}

# Worker service account: subscribe to and acknowledge messages.
resource "google_pubsub_subscription_iam_member" "worker_subscriber" {
  project      = var.project_id
  subscription = google_pubsub_subscription.worker_pull.name
  role         = "roles/pubsub.subscriber"
  member       = "serviceAccount:${var.worker_sa_email}"
}

# Pub/Sub service agent must be able to publish to the DLQ topic when
# max_delivery_attempts is exceeded. Without this, dead-lettering silently fails.
resource "google_pubsub_topic_iam_member" "pubsub_agent_dlq_publisher" {
  project = var.project_id
  topic   = google_pubsub_topic.dlq.name
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:service-${data.google_project.project.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
}

# Pub/Sub service agent also needs subscriber on the source subscription
# to forward to DLQ (GCP requirement for dead-letter forwarding).
resource "google_pubsub_subscription_iam_member" "pubsub_agent_subscriber" {
  project      = var.project_id
  subscription = google_pubsub_subscription.worker_pull.name
  role         = "roles/pubsub.subscriber"
  member       = "serviceAccount:service-${data.google_project.project.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
}

data "google_project" "project" {
  project_id = var.project_id
}
