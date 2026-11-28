resource "azurerm_user_assigned_identity" "AppManagedIdentity" {
  name                = "LSE-AppManagedIdentity"
  resource_group_name = azurerm_resource_group.LSE-rg.name
  location            = azurerm_resource_group.LSE-rg.location

  lifecycle {
    ignore_changes = [
      tags["created-on"],
    ]
  }
}

resource "azurerm_federated_identity_credential" "AppFederation" {
  name                      = "LSE-AppFederation"
  user_assigned_identity_id = azurerm_user_assigned_identity.AppManagedIdentity.id

  issuer   = azurerm_kubernetes_cluster.K8sCluster.oidc_issuer_url
  subject  = "system:serviceaccount:learningsteps:learningsteps-api"
  audience = ["api://AzureADTokenExchange"]
}

resource "azurerm_federated_identity_credential" "BootstrapFederation" {
  name                      = "LSE-BootstrapFederation"
  user_assigned_identity_id = azurerm_user_assigned_identity.PostgresAdminManagedIdentity.id

  issuer   = azurerm_kubernetes_cluster.K8sCluster.oidc_issuer_url
  subject  = "system:serviceaccount:learningsteps:db-bootstrap"
  audience = ["api://AzureADTokenExchange"]
}
