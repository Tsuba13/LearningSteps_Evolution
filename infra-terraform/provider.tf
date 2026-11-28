terraform {
  required_version = ">= 1.5.0"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }

    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.0"
    }

    kubernetes = {
      source = "hashicorp/kubernetes"
    }
  }
}

provider "azurerm" {
  features {}
}

provider "kubernetes" {
  config_path    = pathexpand("~/.kube/config")
  config_context = "KubernetesCluster"
}
