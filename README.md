# terraform-azurerm-alerts-proxy

Terraform module companion for [bonddim/azure-alerts-proxy](https://github.com/bonddim/azure-alerts-proxy). It deploys the Azure infrastructure needed to run the alert proxy as an Azure Functions custom handler and deliver Azure Monitor alerts to Slack.

The application behavior, release packages, and container images live in the app repository. This module focuses on provisioning the Azure runtime and wiring Azure Monitor to the proxy.

## What It Creates

- Windows Consumption Function App running the proxy `package.zip` from `package_url`.
- Azure Monitor Action Group with an Azure Function receiver using common alert schema.
- Application Insights and Log Analytics workspace for function observability.
- Key Vault secret for the Slack bot token.
- Storage account for the Function App runtime and alert message state.
- Optional subscription Alert Processing Rule that forwards all subscription alerts to the Action Group.
- Optional email Action Group and Function App HTTP 5xx metric alert for proxy failures.

## Usage

```hcl
module "alerts_proxy" {
  source = "bonddim/alerts-proxy/azurerm"

  naming = {
    prefixes      = ["alerts-proxy"]
    random_length = 4
  }

  location = "eastus"

  slack_bot_token       = var.slack_bot_token
  slack_default_channel = "#alerts"

  alert_processing_rule_enabled = true

  slack_channel_routes = [
    {
      service = "Prometheus"
      labels = {
        namespace = "production"
      }
      channel = "#prod-alerts"
    },
    {
      service = "Prometheus"
      labels = {
        namespace = "qa"
      }
      channel = "#qa-alerts"
    }
  ]

  function_failure_email_receivers = [
    "platform@example.com"
  ]
}
```

Pass the Slack token at apply time so it is not written to Terraform state:

```bash
TF_VAR_slack_bot_token="xoxb-..." terraform apply
```

## Inputs

Required:

- `naming`: Resource naming configuration. Provide at least one prefix, suffix, or random length.
- `location`: Azure region for the deployed resources.
- `slack_bot_token`: Slack bot token. This is sensitive and ephemeral.
- `slack_default_channel`: Slack channel name or ID used when no route matches.

Optional:

- `slack_channel_routes`: Ordered routing rules encoded into `SLACK_CHANNEL_ROUTES` for namespace or label-based Slack channel routing.
- `package_url`: Public URL of the Azure Functions `package.zip`. Defaults to a release artifact from `bonddim/azure-alerts-proxy`.
- `state_retention_days`: Number of days to retain alert-to-message state records. Defaults to `30`.
- `alert_processing_rule_enabled`: Create the subscription-level Alert Processing Rule. Defaults to `true`.
- `function_failure_email_receivers`: Email addresses for optional proxy failure notifications. Defaults to `[]`.
- `tags`: Tags applied to created Azure resources. Defaults to `{}`.

## Outputs

- `alerts_trigger_url`: Sensitive Azure Function trigger URL for the `alerts` endpoint.
- `action_group_id`: Resource ID of the default Action Group wired to the proxy.

## Notes

- `slack_bot_token` is an ephemeral Terraform variable and is written to Key Vault through an ephemeral AzAPI action, so the token value does not land in Terraform state.
- Common alert schema is enabled on the Action Group Azure Function receiver with `useCommonAlertSchema = true`.
- When `alert_processing_rule_enabled` is true, the module creates an Alert Processing Rule that adds default Action Group to all subscription alerts.
- `package_url` points to the deployable Azure Functions package produced by the app repository. Override it to pin or test a specific release.
