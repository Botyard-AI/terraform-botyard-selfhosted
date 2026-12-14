# Applies the example with every provider mocked: proves the wiring between
# the bot and the module, which registers the identity (and that it has no
# dependency cycle)
# without AWS, a cluster or a Botyard organization.

mock_provider "aws" {
  override_data {
    target = data.aws_eks_cluster.this
    values = {
      endpoint              = "https://EXAMPLE.gr7.eu-central-1.eks.amazonaws.com"
      certificate_authority = [{ data = "ZXhhbXBsZQ==" }]
      identity              = [{ oidc = [{ issuer = "https://oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B71EXAMPLE" }] }]
    }
  }
}

mock_provider "helm" {}
mock_provider "kubernetes" {}

mock_provider "botyard" {
  override_resource {
    target = botyard_bot.this
    values = {
      id   = "3f2c9a1e-7b4d-4e8a-9c61-0d5b2e7f8a90"
      slug = "eks-runtime"
    }
  }

  override_resource {
    target = module.runtime.botyard_bot_workload_identity.this
    values = {
      id     = "9b1d2c3e-4f50-4a6b-8c7d-8e9f0a1b2c3d"
      bot_id = "3f2c9a1e-7b4d-4e8a-9c61-0d5b2e7f8a90"
    }
  }
}

variables {
  region        = "eu-central-1"
  cluster_name  = "flatpay-prod"
  chart_version = "2.0.336"
}

run "wiring" {
  command = apply

  assert {
    condition = module.runtime.workload_identity == {
      issuer   = "https://oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B71EXAMPLE"
      subject  = "system:serviceaccount:botyard:botyard-runtime"
      audience = "botyard"
    } && module.runtime.bot_id == "3f2c9a1e-7b4d-4e8a-9c61-0d5b2e7f8a90"
    error_message = "The module must register the cluster's issuer and the runtime's service account on the bot."
  }

  assert {
    condition     = yamldecode(module.runtime.chart_values).workloadIdentity.botId == "3f2c9a1e-7b4d-4e8a-9c61-0d5b2e7f8a90"
    error_message = "The chart must get the bot's id."
  }

  assert {
    condition     = botyard_bot.this.native_config.host_policy.root == "/var/lib/botyard/workspaces" && botyard_bot.this.hosting_type == "self_hosted"
    error_message = "The bot must request the host policy."
  }
}
