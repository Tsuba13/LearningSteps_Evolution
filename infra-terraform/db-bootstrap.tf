variable "bootstrap_image_tag" {
  description = "Existing commit SHA tag of the learningsteps image containing asyncpg and azure-identity"
  type        = string
}

resource "kubernetes_config_map_v1" "DBBootstrap" {
  metadata {
    name      = "learningsteps-db-bootstrap"
    namespace = kubernetes_namespace_v1.LearningSteps.metadata[0].name
  }
  data = {
    "bootstrap.py" = file("${path.module}/db-bootstrap.py")
  }
}

resource "kubernetes_job_v1" "DBBootstrap" {
  metadata {
    name      = "learningsteps-db-bootstrap"
    namespace = kubernetes_namespace_v1.LearningSteps.metadata[0].name
  }
  spec {
    backoff_limit           = 5
    active_deadline_seconds = 600
    template {
      metadata {
        labels = {
          "azure.workload.identity/use" = "true"
        }
      }
      spec {
        service_account_name            = kubernetes_service_account_v1.DB-Bootstrap.metadata[0].name
        restart_policy                  = "Never"
        automount_service_account_token = false
        container {
          name    = "bootstrap"
          image   = "${azurerm_container_registry.ACR-tf.login_server}/learningsteps:${var.bootstrap_image_tag}"
          command = ["python", "-B", "/bootstrap/bootstrap.py"]
          dynamic "env" {
            for_each = {
              PGHOST           = azurerm_postgresql_flexible_server.PostgresServer.fqdn
              PGADMIN          = azurerm_user_assigned_identity.PostgresAdminManagedIdentity.name
              APP_DATABASE     = azurerm_postgresql_flexible_server_database.LearningStepsDB.name
              APP_ROLE         = azurerm_user_assigned_identity.AppManagedIdentity.name
              APP_PRINCIPAL_ID = azurerm_user_assigned_identity.AppManagedIdentity.principal_id
            }
            content {
              name  = env.key
              value = env.value
            }
          }
          volume_mount {
            name       = "script"
            mount_path = "/bootstrap"
            read_only  = true
          }
        }
        volume {
          name = "script"
          config_map {
            name = kubernetes_config_map_v1.DBBootstrap.metadata[0].name
          }
        }
      }
    }
  }
  wait_for_completion = true
  timeouts {
    create = "12m"
    update = "12m"
  }
  depends_on = [
    azurerm_postgresql_flexible_server_active_directory_administrator.PostgresAdmin,
    azurerm_federated_identity_credential.BootstrapFederation,
    azurerm_role_assignment.AKSImagePull,
  ]
  lifecycle {
    replace_triggered_by = [kubernetes_config_map_v1.DBBootstrap]
  }
}
