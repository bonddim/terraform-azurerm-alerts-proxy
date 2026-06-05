data "azapi_client_config" "current" {}

data "azurecaf_name" "this" {
  for_each = toset([
    "azurerm_resource_group",
    "azurerm_app_service_plan",
    "azurerm_application_insights",
    "azurerm_key_vault",
    "azurerm_log_analytics_workspace",
    "azurerm_monitor_action_group",
    "azurerm_storage_account",
    "azurerm_windows_function_app",
  ])

  resource_type = each.key
  prefixes      = var.naming.prefixes
  suffixes      = var.naming.suffixes
  random_length = var.naming.random_length
  clean_input   = true
}

locals {
  role_kv_secrets_user    = "${data.azapi_client_config.current.subscription_resource_id}/providers/Microsoft.Authorization/roleDefinitions/4633458b-17de-408a-b874-0445c86b69e6"
  role_kv_secrets_officer = "${data.azapi_client_config.current.subscription_resource_id}/providers/Microsoft.Authorization/roleDefinitions/b86a8fe4-44ce-4948-aee5-eccb2c155cd7"
}

################################################################################
### Resource Group
################################################################################
resource "azapi_resource" "rg" {
  type      = "Microsoft.Resources/resourceGroups@2023-07-01"
  name      = data.azurecaf_name.this["azurerm_resource_group"].result
  parent_id = data.azapi_client_config.current.subscription_resource_id
  location  = var.location
  tags      = var.tags
}

################################################################################
### Storage Account
################################################################################
# Windows Consumption requires an Azure Files content share, which is
# mounted via an access key (Azure Files has no managed-identity option), so
# shared key access is enabled and the function's managed identity is not used for storage authentication.
resource "azapi_resource" "storage" {
  type      = "Microsoft.Storage/storageAccounts@2023-05-01"
  name      = data.azurecaf_name.this["azurerm_storage_account"].result
  parent_id = azapi_resource.rg.id
  location  = azapi_resource.rg.location
  tags      = var.tags

  body = {
    sku  = { name = "Standard_LRS" }
    kind = "StorageV2"
    properties = {
      minimumTlsVersion        = "TLS1_2"
      allowSharedKeyAccess     = true
      allowBlobPublicAccess    = false
      supportsHttpsTrafficOnly = true
      publicNetworkAccess      = "Enabled"
    }
  }

  response_export_values = ["properties.primaryEndpoints"]
}

resource "azapi_resource_action" "storage_keys" {
  type                   = "Microsoft.Storage/storageAccounts@2023-05-01"
  resource_id            = azapi_resource.storage.id
  action                 = "listKeys"
  method                 = "POST"
  response_export_values = ["keys"]
}

locals {
  storage_conn = "DefaultEndpointsProtocol=https;AccountName=${azapi_resource.storage.name};AccountKey=${azapi_resource_action.storage_keys.output.keys[0].value};EndpointSuffix=core.windows.net"
}

################################################################################
# Observability
################################################################################
resource "azapi_resource" "law" {
  type      = "Microsoft.OperationalInsights/workspaces@2023-09-01"
  name      = data.azurecaf_name.this["azurerm_log_analytics_workspace"].result
  parent_id = azapi_resource.rg.id
  location  = azapi_resource.rg.location
  tags      = var.tags

  body = {
    properties = {
      sku             = { name = "PerGB2018" }
      retentionInDays = 30
    }
  }
}

resource "azapi_resource" "appinsights" {
  type      = "Microsoft.Insights/components@2020-02-02"
  name      = data.azurecaf_name.this["azurerm_application_insights"].result
  parent_id = azapi_resource.rg.id
  location  = azapi_resource.rg.location
  tags      = var.tags

  body = {
    kind = "web"
    properties = {
      Application_Type    = "web"
      WorkspaceResourceId = azapi_resource.law.id
    }
  }

  response_export_values = ["properties.ConnectionString"]
}

################################################################################
# Key Vault (RBAC) holding the Slack bot token
################################################################################
resource "azapi_resource" "vault" {
  type      = "Microsoft.KeyVault/vaults@2026-02-01"
  name      = data.azurecaf_name.this["azurerm_key_vault"].result
  parent_id = azapi_resource.rg.id
  location  = azapi_resource.rg.location
  tags      = var.tags

  body = {
    properties = {
      tenantId                  = data.azapi_client_config.current.tenant_id
      sku                       = { family = "A", name = "standard" }
      enableRbacAuthorization   = true
      enableSoftDelete          = true
      softDeleteRetentionInDays = 7
      publicNetworkAccess       = "Enabled"

    }
  }

  response_export_values = ["properties.vaultUri"]
}

# Allow the principal running Terraform to write the secret (RBAC vault).
resource "azapi_resource" "role_assignment_tf_kv_officer" {
  type      = "Microsoft.Authorization/roleAssignments@2022-04-01"
  name      = uuidv5("url", "${azapi_resource.vault.id}|${local.role_kv_secrets_officer}|${data.azapi_client_config.current.object_id}")
  parent_id = azapi_resource.vault.id

  body = {
    properties = {
      roleDefinitionId = local.role_kv_secrets_officer
      principalId      = data.azapi_client_config.current.object_id
    }
  }
}

data "azapi_resource_id" "secret" {
  type      = "Microsoft.KeyVault/vaults/secrets@2026-02-01"
  parent_id = azapi_resource.vault.id
  name      = "slack-bot-token"
}

ephemeral "azapi_resource_action" "put_secret" {
  type        = "Microsoft.KeyVault/vaults/secrets@2026-02-01"
  resource_id = data.azapi_resource_id.secret.id
  method      = "PUT"
  body = {
    properties = {
      contentType = "slack-bot-token"
      value       = var.slack_bot_token
    }
  }

  retry = {
    error_message_regex = ["Forbidden", "AuthorizationFailed", "does not have secrets"]
  }

  depends_on = [azapi_resource.role_assignment_tf_kv_officer]
}

################################################################################
# Windows Consumption (Y1) function app — Go custom handler, run-from-package
################################################################################
resource "azapi_resource" "plan" {
  type      = "Microsoft.Web/serverfarms@2025-03-01"
  name      = data.azurecaf_name.this["azurerm_app_service_plan"].result
  parent_id = azapi_resource.rg.id
  location  = azapi_resource.rg.location
  tags      = var.tags

  body = {
    kind = "functionapp"
    sku = {
      tier = "Dynamic",
      name = "Y1"
    }
    properties = {
      reserved = false
    }
  }
}

resource "azapi_resource" "function" {
  type      = "Microsoft.Web/sites@2025-03-01"
  name      = data.azurecaf_name.this["azurerm_windows_function_app"].result
  parent_id = azapi_resource.rg.id
  location  = azapi_resource.rg.location
  tags      = var.tags

  identity {
    type = "SystemAssigned"
  }

  body = {
    kind = "functionapp"
    properties = {
      serverFarmId              = azapi_resource.plan.id
      httpsOnly                 = true
      keyVaultReferenceIdentity = "SystemAssigned"
      publicNetworkAccess       = "Enabled"
      siteConfig = {
        appSettings = [
          { name : "APPLICATIONINSIGHTS_CONNECTION_STRING", value : azapi_resource.appinsights.output.properties.ConnectionString },
          { name : "AzureWebJobsStorage", value : local.storage_conn },
          { name : "FUNCTIONS_EXTENSION_VERSION", value : "~4" },
          { name : "FUNCTIONS_WORKER_RUNTIME", value : "custom" },
          { name : "SLACK_BOT_TOKEN", value : "@Microsoft.KeyVault(SecretUri=${azapi_resource.vault.output.properties.vaultUri}secrets/slack-bot-token)" },
          { name : "SLACK_CHANNEL_ROUTES", value : jsonencode(var.slack_channel_routes) },
          { name : "SLACK_DEFAULT_CHANNEL", value : var.slack_default_channel },
          { name : "STATE_RETENTION_DAYS", value : tostring(var.state_retention_days) },
          { name : "WEBSITE_CONTENTAZUREFILECONNECTIONSTRING", value : local.storage_conn },
          { name : "WEBSITE_CONTENTSHARE", value : "website-contentshare" },
          { name : "WEBSITE_RUN_FROM_PACKAGE", value : var.package_url },
        ]
        ftpsState                              = "Disabled"
        minTlsVersion                          = "1.2"
        scmIpSecurityRestrictionsDefaultAction = "Deny"
        scmType                                = "None"
        use32BitWorkerProcess                  = false
      }
    }
  }

  response_export_values = ["properties.defaultHostName"]

  lifecycle {
    ignore_changes = [
      tags["hidden-link: /app-insights-resource-id"]
    ]
  }
}

locals {
  function_principal_id = azapi_resource.function.identity[0].principal_id
}

################################################################################
# Role assignments for the function's managed identity
################################################################################
resource "azapi_resource" "role_assignment_func_kv_user" {
  type      = "Microsoft.Authorization/roleAssignments@2022-04-01"
  name      = uuidv5("url", "${azapi_resource.vault.id}|${local.role_kv_secrets_user}|${local.function_principal_id}")
  parent_id = azapi_resource.vault.id

  body = {
    properties = {
      roleDefinitionId = local.role_kv_secrets_user
      principalId      = local.function_principal_id
      principalType    = "ServicePrincipal"
    }
  }
}

# Restart after app settings + KV role so run-from-package is fetched and the
# SLACK_BOT_TOKEN Key Vault reference resolves; the host loads the HTTP function.
resource "azapi_resource_action" "restart" {
  type        = "Microsoft.Web/sites@2025-03-01"
  resource_id = azapi_resource.function.id
  action      = "restart"
  method      = "POST"

  depends_on = [
    azapi_resource.role_assignment_func_kv_user
  ]
}

# Fetch the default host (function) key to build the trigger URL, after restart.
resource "azapi_resource_action" "host_keys" {
  type                   = "Microsoft.Web/sites@2025-03-01"
  resource_id            = azapi_resource.function.id
  action                 = "host/default/listkeys"
  method                 = "POST"
  response_export_values = ["*"]

  depends_on = [azapi_resource_action.restart]
}

locals {
  function_default_key = try(azapi_resource_action.host_keys.output.functionKeys.default, "")
  alerts_trigger_url   = "https://${azapi_resource.function.output.properties.defaultHostName}/api/alerts?code=${local.function_default_key}"
}

################################################################################
# Action Group wired to this function
################################################################################
resource "azapi_resource" "action_group" {
  type      = "Microsoft.Insights/actionGroups@2023-01-01"
  name      = data.azurecaf_name.this["azurerm_monitor_action_group"].result
  parent_id = azapi_resource.rg.id
  location  = "Global"
  tags      = var.tags

  body = {
    properties = {
      groupShortName = "amproxy"
      enabled        = true
      azureFunctionReceivers = [
        {
          name                  = azapi_resource.function.name
          functionAppResourceId = azapi_resource.function.id
          functionName          = "alerts"
          httpTriggerUrl        = local.alerts_trigger_url
          useCommonAlertSchema  = true
        }
      ]
    }
  }

  depends_on = [azapi_resource_action.host_keys]
}

resource "azapi_resource" "alert_processing_rule" {
  count = var.alert_processing_rule_enabled ? 1 : 0

  type      = "Microsoft.AlertsManagement/actionRules@2021-08-08"
  name      = "${azapi_resource.action_group.name}-apr"
  parent_id = azapi_resource.rg.id
  location  = "Global"
  tags      = var.tags

  body = {
    properties = {
      description = "Add default action group to all alerts in the subscription, ensuring they get routed to this function if not already assigned an action group."
      enabled     = true
      scopes      = [data.azapi_client_config.current.subscription_resource_id]
      actions = [
        {
          actionType     = "AddActionGroups"
          actionGroupIds = [azapi_resource.action_group.id]
        }
      ]
    }
  }
}

################################################################################
# Optional self-monitoring: notify email receivers when this function records
# HTTP 5xx responses on the Function App resource.
################################################################################
resource "azapi_resource" "function_failure_action_group" {
  count = length(var.function_failure_email_receivers) > 0 ? 1 : 0

  type      = "Microsoft.Insights/actionGroups@2023-01-01"
  name      = "${azapi_resource.function.name}-failures"
  parent_id = azapi_resource.rg.id
  location  = "Global"
  tags      = var.tags

  body = {
    properties = {
      groupShortName = "funcfail"
      enabled        = true
      emailReceivers = [
        for receiver in var.function_failure_email_receivers : {
          name                 = receiver
          emailAddress         = receiver
          useCommonAlertSchema = true
        }
      ]
    }
  }
}

resource "azapi_resource" "function_failures_alert" {
  count = length(var.function_failure_email_receivers) > 0 ? 1 : 0

  type      = "Microsoft.Insights/metricAlerts@2018-03-01"
  name      = "${azapi_resource.function.name}-failures"
  parent_id = azapi_resource.rg.id
  location  = "global"
  tags      = var.tags

  body = {
    properties = {
      description         = "Alerts when ${azapi_resource.function.name} returns HTTP 5xx responses."
      severity            = 1
      enabled             = true
      scopes              = [azapi_resource.function.id]
      evaluationFrequency = "PT1M"
      windowSize          = "PT5M"
      autoMitigate        = true
      criteria = {
        "odata.type" = "Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria"
        allOf = [
          {
            name            = "HttpServerErrors"
            criterionType   = "StaticThresholdCriterion"
            metricNamespace = "Microsoft.Web/sites"
            metricName      = "Http5xx"
            operator        = "GreaterThan"
            threshold       = 1
            timeAggregation = "Total"
          }
        ]
      }
      actions = [
        { actionGroupId = azapi_resource.function_failure_action_group[0].id }
      ]
    }
  }
}
