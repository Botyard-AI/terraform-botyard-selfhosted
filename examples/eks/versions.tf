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
    # botyard_bot_workload_identity ships in the provider's 1.0 line, which is
    # not on the Registry yet. Terraform never selects a pre-release for a
    # range constraint, so to try a release candidate pin it exactly
    # (version = "1.0.0-rc.1").
    botyard = {
      source  = "botyard-ai/botyard"
      version = "~> 1.0"
    }
  }
}
