# Workload identity, the default enrollment method. Mocked providers, plan only:
# nothing here talks to a cluster.

mock_provider "helm" {}
mock_provider "kubernetes" {}

variables {
  chart_version   = "2.0.336"
  bot_id          = "3f2c9a1e-7b4d-4e8a-9c61-0d5b2e7f8a90"
  oidc_issuer_url = "https://oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B71EXAMPLE"
}

run "defaults" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.this.values[1]).workloadIdentity == { enabled = true, botId = "3f2c9a1e-7b4d-4e8a-9c61-0d5b2e7f8a90", audience = "botyard" }
    error_message = "workloadIdentity values are wrong."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).enrollment == { existingSecret = "", secretKey = "token", token = "", deviceLabel = "" }
    error_message = "Workload identity must set no enrollment input: the chart refuses both at once."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).fullnameOverride == "botyard-runtime" && yamldecode(helm_release.this.values[1]).serviceAccount == { create = true, name = "botyard-runtime", annotations = {} }
    error_message = "Names must be pinned to release_name."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).privilege == "locked" && yamldecode(helm_release.this.values[1]).hostPolicy == {}
    error_message = "Defaults must be locked with no host tools."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).extraEnv == [{ name = "BOTYARD_HOST_TOOL_AUDIT", value = "on" }]
    error_message = "Host-tool audit must default to on."
  }

  assert {
    condition = output.workload_identity == {
      issuer   = "https://oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B71EXAMPLE"
      subject  = "system:serviceaccount:botyard:botyard-runtime"
      audience = "botyard"
    }
    error_message = "workload_identity output must match what the chart's pod presents."
  }

  assert {
    condition     = kubernetes_namespace_v1.this[0].metadata[0].labels["pod-security.kubernetes.io/enforce"] == "restricted"
    error_message = "A locked runtime's namespace must enforce the restricted Pod Security level."
  }

  assert {
    condition     = length(kubernetes_secret_v1.enrollment) == 0 && length(kubernetes_config_map_v1.extra_ca) == 0
    error_message = "Workload identity must not create an enrollment Secret."
  }

  assert {
    condition     = helm_release.this.repository == "oci://ghcr.io/botyard-ai/charts" && helm_release.this.chart == "botyard-runtime-selfhosted" && helm_release.this.version == "2.0.336"
    error_message = "Chart source is wrong."
  }

  assert {
    condition     = output.egress_hosts == ["api.botyard.io", "runtime.botyard.io", "hel1.your-objectstorage.com", "botyard-api.hel1.your-objectstorage.com", "ghcr.io"]
    error_message = "Egress checklist is wrong."
  }

  assert {
    condition     = output.pod_name == "botyard-runtime-0" && output.state_volume_claim_name == "state-botyard-runtime-0"
    error_message = "Derived names are wrong."
  }
}

run "custom_names_change_subject" {
  command = plan

  variables {
    release_name               = "flatpay-ops"
    namespace                  = "bots"
    service_account_name       = "flatpay-ops-runtime"
    workload_identity_audience = "botyard-flatpay"
  }

  assert {
    condition     = output.workload_identity.subject == "system:serviceaccount:bots:flatpay-ops-runtime" && output.workload_identity.audience == "botyard-flatpay"
    error_message = "Subject must follow namespace and service account."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).workloadIdentity.audience == "botyard-flatpay"
    error_message = "Audience must reach the chart."
  }
}

run "existing_namespace" {
  command = plan

  variables {
    create_namespace = false
    namespace        = "platform-bots"
  }

  assert {
    condition     = length(kubernetes_namespace_v1.this) == 0 && helm_release.this.namespace == "platform-bots"
    error_message = "create_namespace = false must install into the existing namespace."
  }
}

run "refused_on_chart_without_workload_identity" {
  command = plan

  variables {
    chart_version = "2.0.335"
  }

  expect_failures = [var.enrollment_method]
}

run "refused_on_older_major" {
  command = plan

  variables {
    chart_version = "1.7.2414"
  }

  expect_failures = [var.enrollment_method]
}

run "accepted_on_next_minor" {
  command = plan

  variables {
    chart_version = "2.1.0"
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).workloadIdentity.enabled
    error_message = "2.1.0 must be accepted."
  }
}

run "requires_bot_id" {
  command = plan

  variables {
    bot_id = null
  }

  expect_failures = [var.bot_id]
}

run "bot_id_must_be_uuid" {
  command = plan

  variables {
    bot_id = "my-bot"
  }

  expect_failures = [var.bot_id]
}

run "refuses_reserved_audience" {
  command = plan

  variables {
    workload_identity_audience = "sts.amazonaws.com"
  }

  expect_failures = [var.workload_identity_audience]
}

run "refuses_default_service_account" {
  command = plan

  variables {
    service_account_name = "default"
  }

  expect_failures = [var.service_account_name]
}

run "refuses_enrollment_token_alongside" {
  command = plan

  variables {
    enrollment_token = "byet_example_not_a_real_token"
  }

  expect_failures = [var.enrollment_token_secret_name]
}

run "refuses_privileged" {
  command = plan

  variables {
    privilege          = "privileged"
    runtime_class_name = "kata"
  }

  expect_failures = [var.privilege]
}

run "warns_without_issuer" {
  command = plan

  variables {
    oidc_issuer_url = null
  }

  expect_failures = [check.workload_identity_issuer]
}
