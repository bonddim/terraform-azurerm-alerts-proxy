terraform {
  # >= 1.11 required for ephemeral input variables + write-only arguments
  # (azapi sensitive_body), used to keep the Slack bot token out of state.
  required_version = ">= 1.14"

  required_providers {
    azurecaf = {
      source  = "aztfmod/azurecaf"
      version = "~> 1.2"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.0"
    }
  }
}
