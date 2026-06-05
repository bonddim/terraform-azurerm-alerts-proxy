output "alerts_trigger_url" {
  description = "Full HTTP trigger URL (including the function key) to wire into an Action Group azureFunctionReceivers."
  value       = local.alerts_trigger_url
  sensitive   = true
}

output "action_group_id" {
  description = "Resource ID of the Action Group wired to the function. Attach it to your alert rules."
  value       = azapi_resource.action_group.id
}
