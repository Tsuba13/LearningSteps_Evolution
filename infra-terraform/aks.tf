resource "azurerm_user_assigned_identity" "AKSManagedIdentity" {
  name                = "LSE-AKSManagedIdentity"
  resource_group_name = azurerm_resource_group.LSE-rg.name
  location            = azurerm_resource_group.LSE-rg.location

  lifecycle {
    ignore_changes = [
      tags["created-on"],
    ]
  }
}

resource "azurerm_role_assignment" "AKSSubnetAccess" {
  principal_id         = azurerm_user_assigned_identity.AKSManagedIdentity.principal_id
  role_definition_name = "Network Contributor"
  scope                = azurerm_subnet.AKSSubnet.id
}

resource "azurerm_kubernetes_cluster" "K8sCluster" {
  name                = "KubernetesCluster"
  resource_group_name = azurerm_resource_group.LSE-rg.name
  location            = var.ExemptedLocation

  depends_on = [
    azurerm_role_assignment.AKSSubnetAccess,
  ]

  dns_prefix = "lsevo-aks"

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.AKSManagedIdentity.id]
  }

  default_node_pool {
    name                        = "aksnode"
    node_count                  = 3
    vm_size                     = "Standard_D2s_v6"
    vnet_subnet_id              = azurerm_subnet.AKSSubnet.id
    temporary_name_for_rotation = "aksnode2"

    upgrade_settings {
      drain_timeout_in_minutes      = 0
      max_surge                     = 2
      node_soak_duration_in_minutes = 0
    }
  }

  node_provisioning_profile {
    mode = "Manual"
  }

  network_profile {
    network_policy      = "azure"
    network_plugin      = "azure"
    network_plugin_mode = "overlay"

    pod_cidr       = "10.244.0.0/16"
    service_cidr   = "10.96.0.0/16"
    dns_service_ip = "10.96.0.10"
  }

  api_server_access_profile {
    authorized_ip_ranges = ["92.208.145.74/32"]
  }

  oidc_issuer_enabled               = true
  workload_identity_enabled         = true
  role_based_access_control_enabled = true

  lifecycle {
    ignore_changes = [
      tags["created-on"],
    ]
  }
}

resource "azurerm_role_assignment" "AKSImagePull" {
  principal_id         = azurerm_kubernetes_cluster.K8sCluster.kubelet_identity[0].object_id
  role_definition_name = "Container Registry Repository Reader"
  scope                = azurerm_container_registry.ACR-tf.id

  condition_version = "2.0"
  condition         = <<-EOT
    (
      (
        !(ActionMatches{'Microsoft.ContainerRegistry/registries/repositories/content/read'})
        AND
        !(ActionMatches{'Microsoft.ContainerRegistry/registries/repositories/metadata/read'})
      )
      OR
      (
        @Request[Microsoft.ContainerRegistry/registries/repositories:name]
        StringEqualsIgnoreCase 'learningsteps'
      )
    )
  EOT
}

resource "kubernetes_config_map_v1" "LearningStepsAPIConfig" {
  metadata {
    name      = "learningsteps-api-config"
    namespace = kubernetes_namespace_v1.LearningSteps.metadata[0].name
  }

  data = {
    DATABASE_URL = format(
      "postgresql://%s@%s:5432/%s",
      azurerm_user_assigned_identity.AppManagedIdentity.name,
      azurerm_postgresql_flexible_server.PostgresServer.fqdn,
      azurerm_postgresql_flexible_server_database.LearningStepsDB.name,
    )
  }
}
