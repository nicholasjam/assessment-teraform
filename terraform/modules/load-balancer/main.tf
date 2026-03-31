# modules/load-balancer/main.tf
#
# Global HTTPS load balancer pointing to the public API Cloud Run service.
# Architecture:
#   DNS → Global static IP
#        → HTTPS forwarding rule (SSL termination)
#        → URL map
#        → Backend service (Cloud Armor policy attached here)
#        → Serverless NEG → Cloud Run API service
#
# HTTP is redirected to HTTPS at the forwarding rule level — no plaintext
# traffic reaches the backend.

# ── Static External IP ────────────────────────────────────────────────────────

resource "google_compute_global_address" "lb_ip" {
  project      = var.project_id
  name         = "${var.environment}-api-lb-ip"
  address_type = "EXTERNAL"
  ip_version   = "IPV4"
  description  = "Static IP for the ${var.environment} API load balancer — use for DNS A record"
}

# ── Serverless NEG ────────────────────────────────────────────────────────────
#
# A Serverless Network Endpoint Group connects the load balancer to a Cloud
# Run service without requiring instance-level health checks.

resource "google_compute_region_network_endpoint_group" "api_neg" {
  provider              = google-beta
  project               = var.project_id
  name                  = "${var.environment}-api-neg"
  network_endpoint_type = "SERVERLESS"
  region                = regex("https://([a-z]+-[a-z]+[0-9]+)-run\\.googleapis\\.com", var.api_cloud_run_url)[0]

  cloud_run {
    # Extract service name from the Cloud Run URL (format: https://name-hash-region.run.app)
    service = split("-", split(".", split("//", var.api_cloud_run_url)[1])[0])[0]
  }
}

# ── Backend Service ───────────────────────────────────────────────────────────

resource "google_compute_backend_service" "api" {
  provider    = google-beta
  project     = var.project_id
  name        = "${var.environment}-api-backend"
  protocol    = "HTTPS"
  port_name   = "https"
  timeout_sec = 30

  # Attach Cloud Armor policy — rate limiting and geo-restriction enforced here
  security_policy = var.security_policy_id

  backend {
    group = google_compute_region_network_endpoint_group.api_neg.id
  }

  log_config {
    enable      = true
    sample_rate = var.environment == "production" ? 0.1 : 1.0
  }
}

# ── URL Map ───────────────────────────────────────────────────────────────────

resource "google_compute_url_map" "api" {
  project         = var.project_id
  name            = "${var.environment}-api-url-map"
  default_service = google_compute_backend_service.api.id
}

# HTTP → HTTPS redirect map
resource "google_compute_url_map" "https_redirect" {
  project = var.project_id
  name    = "${var.environment}-https-redirect"

  default_url_redirect {
    https_redirect         = true
    redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
    strip_query            = false
  }
}

# ── HTTPS Proxy + Forwarding Rule ─────────────────────────────────────────────

resource "google_compute_target_https_proxy" "api" {
  project          = var.project_id
  name             = "${var.environment}-api-https-proxy"
  url_map          = google_compute_url_map.api.id
  ssl_certificates = [var.ssl_certificate_id]

  # Enforce TLS 1.2 minimum — TLS 1.0/1.1 are deprecated and insecure
  ssl_policy = google_compute_ssl_policy.modern.id
}

resource "google_compute_ssl_policy" "modern" {
  project         = var.project_id
  name            = "${var.environment}-modern-ssl-policy"
  profile         = "MODERN"     # TLS 1.2+, strong cipher suites only
  min_tls_version = "TLS_1_2"
}

resource "google_compute_global_forwarding_rule" "https" {
  project               = var.project_id
  name                  = "${var.environment}-api-https"
  ip_address            = google_compute_global_address.lb_ip.id
  port_range            = "443"
  target                = google_compute_target_https_proxy.api.id
  load_balancing_scheme = "EXTERNAL_MANAGED"
}

# ── HTTP Proxy + Forwarding Rule (redirect only) ──────────────────────────────

resource "google_compute_target_http_proxy" "redirect" {
  project = var.project_id
  name    = "${var.environment}-api-http-redirect"
  url_map = google_compute_url_map.https_redirect.id
}

resource "google_compute_global_forwarding_rule" "http_redirect" {
  project               = var.project_id
  name                  = "${var.environment}-api-http-redirect"
  ip_address            = google_compute_global_address.lb_ip.id
  port_range            = "80"
  target                = google_compute_target_http_proxy.redirect.id
  load_balancing_scheme = "EXTERNAL_MANAGED"
}
