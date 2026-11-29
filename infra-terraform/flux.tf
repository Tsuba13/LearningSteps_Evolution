resource "azurerm_kubernetes_cluster_extension" "Flux" {
  name           = "Flux"
  cluster_id     = azurerm_kubernetes_cluster.K8sCluster.id
  extension_type = "microsoft.flux"
}

resource "azurerm_kubernetes_flux_configuration" "LearningSteps" {
  name       = "learningsteps"
  cluster_id = azurerm_kubernetes_cluster.K8sCluster.id
  namespace  = kubernetes_namespace_v1.LearningSteps.metadata[0].name
  scope      = "namespace"

  git_repository {
    url             = "https://github.com/Tsuba13/LearningSteps_Evolution.git"
    reference_type  = "branch"
    reference_value = "deploy"
  }

  kustomizations {
    name                       = "api"
    path                       = "./k8s-manifests"
    garbage_collection_enabled = false
  }

  depends_on = [azurerm_kubernetes_cluster_extension.Flux]
}

resource "azurerm_kubernetes_flux_configuration" "Monitoring" {
  name       = "monitoring"
  cluster_id = azurerm_kubernetes_cluster.K8sCluster.id
  namespace  = "monitoring"
  scope      = "cluster"

  git_repository {
    url             = "https://github.com/Tsuba13/LearningSteps_Evolution.git"
    reference_type  = "branch"
    reference_value = "deploy"
  }

  kustomizations {
    name                       = "stack"
    path                       = "./monitoring-manifests"
    garbage_collection_enabled = false
  }

  depends_on = [azurerm_kubernetes_cluster_extension.Flux]
}
