output "notification_channel_id" {
  description = "Monitoring notification channel ID (empty if no email provided)"
  value       = length(google_monitoring_notification_channel.email) > 0 ? google_monitoring_notification_channel.email[0].name : ""
}
