# modules/security/main.tf
#
# Covers four areas:
#   1. Cloud Armor — WAF policy on the external load balancer with rate
#      limiting and geo-restriction. Security is enforced at the edge,
#      not bolted on after the fact.
#   2. Secret Manager — all sensitive config (DB passwords, API keys) is
#      stored here; Cloud Run services reference secrets by version, never
#      by value in env vars.
#   3. Google-managed SSL certificate — auto-renewed, no cert management
#      overhead.
#   4. Cloud Storage buckets — DLQ archive and MMS media, both with
#      object versioning and lifecycle policies.

# ── Cloud Armor Security Policy ───────────────────────────────────────────────

resource "google_compute_security_policy" "api_policy" {
  project     = var.project_id
  name        = "${var.environment}-api-security-policy"
  description = "WAF policy for the ${var.environment} public API load balancer"

  # Rule 1000: Rate limit per client IP.
  # Prevents a single customer or bot from monopolising capacity during
  # campaign spikes. The threshold is intentionally conservative for
  # production; relaxed in dev/staging via tfvars.
  rule {
    action   = "throttle"
    priority = 1000
    description = "Rate limit: ${var.rate_limit_threshold} req/min per client IP"

    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }

    rate_limit_options {
      conform_action = "allow"
      exceed_action  = "deny(429)"

      rate_limit_threshold {
        count        = var.rate_limit_threshold
        interval_sec = 60
      }

      enforce_on_key = "IP"
    }
  }

  # Rule 2000: Geo-restriction.
  # Block traffic from countries outside the allowed list. Placed after the
  # rate limit rule so rate-limited requests from allowed countries still
  # get a 429 rather than silently dropped.
  rule {
    action      = "deny(403)"
    priority    = 2000
    description = "Geo-restriction: deny traffic outside allowed countries"

    match {
      expr {
        # Cloud Armor CEL expression: deny if NOT in allowed country list
        expression = "!origin.region_code.matches('${join("|", var.allowed_countries)}')"
      }
    }
  }

  # Rule 3000: OWASP top-10 pre-configured rules.
  # Catches common injection, XSS, and scanner patterns with minimal
  # false-positive risk at sensitivity level 1.
  rule {
    action      = "deny(403)"
    priority    = 3000
    description = "OWASP CRS — SQLi and XSS detection"

    match {
      expr {
        expression = "evaluatePreconfiguredExpr('sqli-v33-stable') || evaluatePreconfiguredExpr('xss-v33-stable')"
      }
    }
  }

  # Default rule: allow all traffic not matched above.
  rule {
    action      = "allow"
    priority    = 2147483647
    description = "Default allow — traffic not matched by rules above is permitted"

    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
  }
}

# ── Managed SSL Certificate ───────────────────────────────────────────────────
#
# Google-managed certs auto-renew before expiry. The domain must resolve
# to the load balancer IP before provisioning completes (can take up to 1h).

resource "google_compute_managed_ssl_certificate" "api_cert" {
  provider = google-beta
  project  = var.project_id
  name     = "${var.environment}-api-cert"

  managed {
    domains = [var.domain_name]
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ── Secret Manager ────────────────────────────────────────────────────────────
#
# Secrets are provisioned here (empty); values are set out-of-band by
# operators or a bootstrap process. Cloud Run services reference the
# secret version; Terraform never stores the secret value in state.
#
# This pattern prevents secret values from appearing in:
#   - Terraform plan/apply output
#   - GCS state files
#   - GitHub Actions logs

resource "google_secret_manager_secret" "db_password" {
  project   = var.project_id
  secret_id = "${var.environment}-db-password"

  replication {
    auto {}
  }

  labels = {
    environment = var.environment
    managed-by  = "terraform"
  }
}

resource "google_secret_manager_secret" "carrier_api_key" {
  project   = var.project_id
  secret_id = "${var.environment}-carrier-api-key"

  replication {
    auto {}
  }

  labels = {
    environment = var.environment
    managed-by  = "terraform"
  }
}

resource "google_secret_manager_secret" "redis_auth_string" {
  project   = var.project_id
  secret_id = "${var.environment}-redis-auth"

  replication {
    auto {}
  }
}

# ── Secret IAM Bindings ───────────────────────────────────────────────────────
#
# Grant secretAccessor at the resource level, not the project level.
# Each service gets access only to the secrets it actually needs.

# API service: needs DB password (direct write path), not carrier key
resource "google_secret_manager_secret_iam_member" "api_db_password" {
  project   = var.project_id
  secret_id = google_secret_manager_secret.db_password.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${var.api_sa_email}"
}

# Worker: needs DB password and carrier API key
resource "google_secret_manager_secret_iam_member" "worker_db_password" {
  project   = var.project_id
  secret_id = google_secret_manager_secret.db_password.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${var.worker_sa_email}"
}

resource "google_secret_manager_secret_iam_member" "worker_carrier_key" {
  project   = var.project_id
  secret_id = google_secret_manager_secret.carrier_api_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${var.worker_sa_email}"
}

resource "google_secret_manager_secret_iam_member" "worker_redis_auth" {
  project   = var.project_id
  secret_id = google_secret_manager_secret.redis_auth_string.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${var.worker_sa_email}"
}

# ── Cloud Storage: DLQ Archive ────────────────────────────────────────────────

resource "google_storage_bucket" "dlq_archive" {
  project                     = var.project_id
  name                        = "${var.project_id}-${var.environment}-dlq-archive"
  location                    = "US"
  uniform_bucket_level_access = true
  force_destroy               = var.environment != "production"

  versioning {
    enabled = true
  }

  lifecycle_rule {
    action {
      type          = "SetStorageClass"
      storage_class = "NEARLINE"
    }
    condition {
      age = 30
    }
  }

  lifecycle_rule {
    action {
      type          = "SetStorageClass"
      storage_class = "COLDLINE"
    }
    condition {
      age = 90
    }
  }

  # Retain DLQ messages for 1 year for audit/replay purposes
  retention_policy {
    retention_period = 31536000 # 365 days in seconds
  }
}

resource "google_storage_bucket_iam_member" "worker_dlq_writer" {
  bucket = google_storage_bucket.dlq_archive.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${var.worker_sa_email}"
}

# ── Cloud Storage: MMS Media ──────────────────────────────────────────────────

resource "google_storage_bucket" "mms_media" {
  project                     = var.project_id
  name                        = "${var.project_id}-${var.environment}-mms-media"
  location                    = "US"
  uniform_bucket_level_access = true
  force_destroy               = var.environment != "production"

  versioning {
    enabled = false # Media objects are immutable; versioning adds cost with no benefit
  }

  cors {
    origin          = ["https://${var.domain_name}"]
    method          = ["GET", "HEAD"]
    response_header = ["Content-Type"]
    max_age_seconds = 3600
  }

  lifecycle_rule {
    action {
      type          = "SetStorageClass"
      storage_class = "NEARLINE"
    }
    condition {
      age = 90
    }
  }
}

resource "google_storage_bucket_iam_member" "api_media_writer" {
  bucket = google_storage_bucket.mms_media.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${var.api_sa_email}"
}

resource "google_storage_bucket_iam_member" "worker_media_reader" {
  bucket = google_storage_bucket.mms_media.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${var.worker_sa_email}"
}
