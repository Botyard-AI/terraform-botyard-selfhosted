# A self-hosted Botyard bot on an existing EKS cluster, enrolled with workload
# identity: the runtime proves who it is with its projected service-account
# token, so there is no enrollment token to mint, store or rotate.
#
# Credentials, all from the environment, none in this configuration:
# - AWS: the usual provider chain (profile, SSO, or an assumed role). The
#   identity needs EKS access to install into the cluster.
# - Botyard: BOTYARD_API_KEY and BOTYARD_ORG_ID. The key must be a user's
#   Owner key: Botyard refuses bot principals for workload identities.
# The organization must be on Botyard's self-hosted allowlist.

provider "aws" {
  region = var.region
}

data "aws_eks_cluster" "this" {
  name = var.cluster_name
}

locals {
  cluster_ca = base64decode(data.aws_eks_cluster.this.certificate_authority[0].data)

  # Short-lived EKS tokens from the AWS CLI, so no static kubeconfig is needed.
  eks_exec = {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", var.cluster_name, "--region", var.region, "--output", "json"]
  }

  # What the bot may do on its machine. Botyard stores the requested policy
  # on the bot; the runtime enforces the intersection with the machine's own
  # ceiling (the module's host_policy). Here both are the same; a platform
  # team that owns the cluster can set a tighter ceiling than the bot asks for.
  host_policy = {
    service_owner = "native"
    enabled       = ["read", "write", "patch", "exec", "process_status", "process_cancel"]
    root          = "/var/lib/botyard/workspaces"
  }
}

provider "kubernetes" {
  host                   = data.aws_eks_cluster.this.endpoint
  cluster_ca_certificate = local.cluster_ca

  exec {
    api_version = local.eks_exec.api_version
    command     = local.eks_exec.command
    args        = local.eks_exec.args
  }
}

provider "helm" {
  kubernetes = {
    host                   = data.aws_eks_cluster.this.endpoint
    cluster_ca_certificate = local.cluster_ca
    exec                   = local.eks_exec
  }
}

provider "botyard" {}

resource "botyard_bot" "this" {
  name         = var.bot_name
  hosting_type = "self_hosted"
  harness      = "botyard_native"

  native_config = {
    host_policy = local.host_policy
  }
}

module "runtime" {
  source = "../.."

  chart_version = var.chart_version
  image = {
    digest = var.image_digest
  }

  # Taking the id from the identity, not the bot, orders the install after
  # the registration: the pod's first token exchange then finds it.
  bot_id          = botyard_bot_workload_identity.this.bot_id
  oidc_issuer_url = data.aws_eks_cluster.this.identity[0].oidc[0].issuer

  host_policy = local.host_policy

  state_volume_storage_class = var.storage_class

  proxy_url = var.proxy_url
  no_proxy  = var.no_proxy

  # Egress-only: DNS, TCP 443 and the proxy port. Needs NetworkPolicy
  # enforcement in the VPC CNI.
  network_policy = {
    enabled            = true
    extra_egress_ports = var.proxy_url == null ? [] : [{ port = var.proxy_port }]
  }
}

# Registers the runtime's service account as the bot's identity. The module
# computes issuer, subject and audience from its inputs alone, so this does not
# wait for the release.
resource "botyard_bot_workload_identity" "this" {
  bot_slug = botyard_bot.this.slug
  issuer   = module.runtime.workload_identity.issuer
  subject  = module.runtime.workload_identity.subject
  audience = module.runtime.workload_identity.audience

  # Every argument forces replacement. Register the new identity before
  # revoking the old one, so a rename does not cut the running bot off.
  lifecycle {
    create_before_destroy = true
  }
}
