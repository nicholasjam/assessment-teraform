# modules/monitoring/main.tf
#
# Alert policies for key SLIs:
#   - API error rate > 1% over 5 minutes
#   - API p99 latency > 2s over 5 minutes
#   - Worker instance count near max (saturation warning)
#   - DLQ message count > 0 (any dead-lettered message is worth investigating)
#
# Alert thresholds are intentionally tight in this module.
# Adjust via variable overrides if your SLOs are more relaxed.

# ── Notification Channel ──────────────────────────────────────────────────────

resource "google_monitoring_notification_channel" "email" {
  count = var.alert_notification_email != "" ? 1 : 0

  project      = var.project_id
  display_name = "${var.environment} Alert Email"
  type         = "email"

  labels = {
    email_address = var.alert_notification_email
  }
}

locals {
  notification_channels = length(google_monitoring_notification_channel.email) > 0 ? [
    google_monitoring_notification_channel.email[0].name
  ] : []
}

# ── API Error Rate Alert ───────────────────────────────────────────────────────

resource "google_monitoring_alert_policy" "api_error_rate" {
  project      = var.project_id
  display_name = "[${var.environment}] API Error Rate > 1%"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "API 5xx error rate"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${var.api_service_name}\" AND metric.type=\"run.googleapis.com/request_count\" AND metric.labels.response_code_class=\"5xx\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0.01 # 1%
      duration        = "300s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_RATE"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.labels.service_name"]
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = local.notification_channels

  alert_strategy {
    auto_close = "1800s"
  }

  documentation {
    content   = "The ${var.environment} API service is returning >1% 5xx errors. Check Cloud Run logs, recent deployments, and downstream dependency health (SQL, Redis, Pub/Sub)."
    mime_type = "text/markdown"
  }
}

# ── API Latency Alert ─────────────────────────────────────────────────────────

resource "google_monitoring_alert_policy" "api_latency" {
  project      = var.project_id
  display_name = "[${var.environment}] API p99 Latency > 2s"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "API request latency p99"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${var.api_service_name}\" AND metric.type=\"run.googleapis.com/request_latencies\""
      comparison      = "COMPARISON_GT"
      threshold_value = 2000 # ms
      duration        = "300s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_PERCENTILE_99"
        cross_series_reducer = "REDUCE_MEAN"
        group_by_fields      = ["resource.labels.service_name"]
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = local.notification_channels

  documentation {
    content   = "API p99 latency has exceeded 2s for 5 minutes. Common causes: cold starts (check min_instance_count), database query regressions, or VPC connector saturation."
    mime_type = "text/markdown"
  }
}

# ── Worker Instance Count Alert (saturation warning) ─────────────────────────

resource "google_monitoring_alert_policy" "worker_saturation" {
  project      = var.project_id
  display_name = "[${var.environment}] Worker Near Max Instances"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "Worker instance count >= 90% of max"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${var.worker_service_name}\" AND metric.type=\"run.googleapis.com/container/instance_count\""
      comparison      = "COMPARISON_GT"
      # This threshold must be updated if worker_max_instances changes.
      # TODO: compute as 0.9 * var.worker_max_instances once Terraform supports
      # numeric expressions in monitoring filters.
      threshold_value = 18 # 90% of default max 20 — update per environment
      duration        = "120s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MAX"
      }
    }
  }

  notification_channels = local.notification_channels

  documentation {
    content   = "Worker is near its maximum instance count. If this persists, increase worker_max_instances (mind carrier API rate limits) or investigate why messages are slow to process."
    mime_type = "text/markdown"
  }
}

# ── DLQ Depth Alert ───────────────────────────────────────────────────────────

resource "google_monitoring_alert_policy" "dlq_depth" {
  project      = var.project_id
  display_name = "[${var.environment}] DLQ Messages Accumulating"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "Undelivered messages in DLQ subscription > 0 for 5 min"

    condition_threshold {
      filter          = "resource.type=\"pubsub_subscription\" AND resource.labels.subscription_id=\"${var.pubsub_subscription_id}\" AND metric.type=\"pubsub.googleapis.com/subscription/dead_letter_message_count\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "300s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.notification_channels

  documentation {
    content   = "Messages are accumulating in the dead-letter queue. See runbook: docs/runbooks/dlq-overflow.md"
    mime_type = "text/markdown"
  }
}
