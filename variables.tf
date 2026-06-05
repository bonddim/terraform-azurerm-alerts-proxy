variable "naming" {
  type = object({
    prefixes      = optional(list(string), [])
    suffixes      = optional(list(string), [])
    random_length = optional(number, 0)
  })
  description = <<-EOT
  Object containing naming configuration for resources.
    - prefixes: List of prefixes to prepend to the generated name.
    - suffixes: List of suffixes to append to the generated name.
    - random_length: Length of the random string to append to the generated name.
  EOT

  validation {
    condition     = anytrue([length(var.naming.prefixes) > 0, length(var.naming.suffixes) > 0, var.naming.random_length > 0])
    error_message = "At least one of naming.prefixes, naming.suffixes, or naming.random_length must be set to generate resource names."
  }
}

variable "location" {
  type        = string
  description = "Azure region for all resources (Windows Consumption is broadly available)."
}

variable "slack_bot_token" {
  type        = string
  description = "Slack bot token (xoxb-...). Stored in Key Vault via azapi sensitive_body (write-only); never persisted to Terraform state."
  sensitive   = true
  ephemeral   = true
}

variable "slack_default_channel" {
  type        = string
  description = "Default Slack channel id or name (e.g. #alerts) used when an alert has no slack-channel custom property."
}

variable "slack_channel_routes" {
  type = list(object({
    service = optional(string)
    labels  = optional(map(string), {})
    channel = string
  }))
  description = "Ordered Slack channel routing rules. Encoded into SLACK_CHANNEL_ROUTES; first matching rule wins before falling back to slack_default_channel."
  default     = []
}

variable "package_url" {
  type        = string
  description = "Public URL of the function deployment package (package.zip), set as WEBSITE_RUN_FROM_PACKAGE."
  default     = "https://github.com/bonddim/azure-alerts-proxy/releases/download/v0.2.1/package.zip"
}

variable "state_retention_days" {
  type        = number
  description = "Days after which the cleanup timer purges alert→message records."
  default     = 30
}

variable "alert_processing_rule_enabled" {
  type        = bool
  description = "Create an Alert Processing Rule that forwards all subscription alerts to the default Action Group."
  default     = true
}

variable "function_failure_email_receivers" {
  type        = list(string)
  description = "Email receivers for the optional self-monitoring Action Group. When empty, no function execution failure alert is created."
  default     = []
}

variable "tags" {
  type        = map(string)
  description = "Tags applied to all created resources."
  default     = {}
}
