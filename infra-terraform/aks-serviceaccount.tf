resource "kubernetes_namespace_v1" "LearningSteps" {
  metadata {
    name = "learningsteps"
  }
}

resource "kubernetes_service_account_v1" "LearningStepsAPI" {
  metadata {
    name      = "learningsteps-api"
    namespace = kubernetes_namespace_v1.LearningSteps.metadata[0].name

    annotations = {
      "azure.workload.identity/client-id" = azurerm_user_assigned_identity.AppManagedIdentity.client_id
    }
  }
}

resource "kubernetes_service_account_v1" "DB-Bootstrap" {
  automount_service_account_token = false
  metadata {
    name      = "db-bootstrap"
    namespace = kubernetes_namespace_v1.LearningSteps.metadata[0].name

    annotations = {
      "azure.workload.identity/client-id" = azurerm_user_assigned_identity.PostgresAdminManagedIdentity.client_id
    }
  }
}
