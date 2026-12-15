terraform {
  # 1.9 is the first release whose variable validation may refer to other
  # variables, which the cross-input checks in variables.tf rely on.
  required_version = ">= 1.9.0"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0.0, < 4.0.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.36.0, < 4.0.0"
    }
    # 1.0.0 is the first release with botyard_bot_workload_identity.
    botyard = {
      source  = "botyard-ai/botyard"
      version = ">= 1.0.0, < 2.0.0"
    }
  }
}
