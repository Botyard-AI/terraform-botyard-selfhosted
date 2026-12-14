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
    # No version constraint yet, on purpose. botyard_bot_workload_identity is
    # in provider PR #73, which is not merged, and no released version has it:
    # the Registry's latest is 0.9.0. A constraint would have to name a version
    # that does not exist. Add the lower bound (the first release with the
    # resource) before this module is tagged; until then, run it against a
    # provider built from source through a filesystem_mirror, as CI does
    # (.github/workflows/ci.yml).
    # tflint-ignore: terraform_required_providers
    botyard = {
      source = "botyard-ai/botyard"
    }
  }
}
