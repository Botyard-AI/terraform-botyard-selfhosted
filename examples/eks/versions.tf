terraform {
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0, < 7.0.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0.0, < 4.0.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.36.0, < 4.0.0"
    }
    # 1.0.0 is the first release with botyard_bot_workload_identity and
    # native_config.host_policy.
    botyard = {
      source  = "botyard-ai/botyard"
      version = ">= 1.0.0, < 2.0.0"
    }
  }
}
