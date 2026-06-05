terraform {
  required_version = ">= 1.11"
  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.0"
    }
  }
}

provider "azapi" {}

# Requires Azure CLI authenticated on the machine running `terraform apply`
# (`az login`) and bash — the module shells out to `az functionapp deployment
# source config-zip` to deploy the function package.
#
# Pass the token at apply time: `TF_VAR_slack_bot_token=xoxb-... terraform apply`
# (declared ephemeral so it never lands in state or plan files).
variable "slack_bot_token" {
  type      = string
  sensitive = true
  ephemeral = true
}

module "monitor_slack" {
  source = "../../"

  name_prefix         = "amslack"
  location            = "eastus"
  resource_group_name = "amslack-demo-rg"

  slack_bot_token       = var.slack_bot_token
  slack_default_channel = "#alerts"

  # Optional: send email if the notifier function itself records failed executions.
  function_failure_email_receivers = [
    {
      name          = "platform"
      email_address = "platform@example.com"
    }
  ]

  # Point at a published release. Override per environment / version.
  package_url = "https://github.com/OWNER/azure-alerts-proxy/releases/download/v0.1.0/released-package.zip"
}

# An Action Group wired to the function is always created; attach it to your
# alert rules, or wire your own using alerts_trigger_url.
output "action_group_id" {
  value = module.monitor_slack.action_group_id
}

output "alerts_trigger_url" {
  description = "Wire this into an Action Group azureFunctionReceivers."
  value       = module.monitor_slack.alerts_trigger_url
  sensitive   = true
}
