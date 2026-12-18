# Cloud Monitoring alerts written in PromQL over Managed Prometheus metrics from the app.
# Alerts watch prod only (namespace tasky-prod), so dev and qa experiments never page you.

resource "google_monitoring_notification_channel" "email" {
  count        = var.alert_email == "" ? 0 : 1
  display_name = "Tasky alerts"
  type         = "email"
  labels = {
    email_address = var.alert_email
  }
}

locals {
  channels = google_monitoring_notification_channel.email[*].id
}

resource "google_monitoring_alert_policy" "error_rate" {
  display_name = "Tasky prod: 5xx error rate above 5%"
  combiner     = "OR"
  conditions {
    display_name = "5xx ratio"
    condition_prometheus_query_language {
      query               = "sum(rate(tasky_http_requests_total{namespace=\"tasky-prod\",status=~\"5..\"}[5m])) / sum(rate(tasky_http_requests_total{namespace=\"tasky-prod\"}[5m])) > 0.05"
      duration            = "300s"
      evaluation_interval = "60s"
    }
  }
  notification_channels = local.channels
  depends_on            = [google_project_service.apis]
}

resource "google_monitoring_alert_policy" "latency" {
  display_name = "Tasky prod: p95 latency above 500ms"
  combiner     = "OR"
  conditions {
    display_name = "p95 latency"
    condition_prometheus_query_language {
      query               = "histogram_quantile(0.95, sum by (le) (rate(tasky_http_request_seconds_bucket{namespace=\"tasky-prod\"}[5m]))) > 0.5"
      duration            = "300s"
      evaluation_interval = "60s"
    }
  }
  notification_channels = local.channels
  depends_on            = [google_project_service.apis]
}

resource "google_monitoring_dashboard" "tasky" {
  dashboard_json = file("${path.module}/../monitoring/gcp/dashboard.json")
  depends_on     = [google_project_service.apis]
}
