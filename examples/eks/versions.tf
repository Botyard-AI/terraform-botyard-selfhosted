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
    # No version constraint yet: the module needs botyard_bot_workload_identity
    # (provider PR #73) and this example sets native_config.host_policy; no
    # released provider has either (the Registry's latest is 0.9.0). Pin the
    # first release that has both once it exists.
    # tflint-ignore: terraform_required_providers
    botyard = {
      source = "botyard-ai/botyard"
    }
  }
}
