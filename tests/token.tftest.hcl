# Enrollment-token fallback. Mocked providers, plan only.

mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "botyard" {}

variables {
  chart_version     = "2.0.335"
  enrollment_method = "token"
}

run "token_in_module_secret" {
  command = plan

  variables {
    enrollment_token = "byet_example_not_a_real_token"
    device_label     = "flatpay-eks-prod"
  }

  assert {
    condition     = length(kubernetes_secret_v1.enrollment) == 1 && kubernetes_secret_v1.enrollment[0].metadata[0].name == "botyard-runtime-enrollment"
    error_message = "The module must store the token in its own Secret."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).enrollment == { existingSecret = "botyard-runtime-enrollment", secretKey = "token", token = "", deviceLabel = "flatpay-eks-prod" }
    error_message = "The chart must read the token from the module's Secret."
  }

  assert {
    condition     = !strcontains(helm_release.this.values[0], "byet_example") && !strcontains(helm_release.this.values[1], "byet_example")
    error_message = "The token must never be a Helm value: Helm keeps values in its release history."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).workloadIdentity.enabled == false && yamldecode(helm_release.this.values[1]).workloadIdentity.botId == ""
    error_message = "Token mode must not enable workload identity."
  }

  assert {
    condition     = output.workload_identity == null && output.bot_id == null && length(botyard_bot_workload_identity.this) == 0
    error_message = "Token mode must register no workload identity."
  }
}

run "token_from_existing_secret" {
  command = plan

  variables {
    enrollment_token_secret_name = "flatpay-enrollment"
    enrollment_token_secret_key  = "enrollment-token"
  }

  assert {
    condition     = length(kubernetes_secret_v1.enrollment) == 0
    error_message = "An existing Secret must not be duplicated."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).enrollment.existingSecret == "flatpay-enrollment" && yamldecode(helm_release.this.values[1]).enrollment.secretKey == "enrollment-token"
    error_message = "The chart must read the existing Secret."
  }
}

run "requires_a_token_source" {
  command = plan

  expect_failures = [var.enrollment_token_secret_name]
}

run "refuses_both_token_sources" {
  command = plan

  variables {
    enrollment_token             = "byet_example_not_a_real_token"
    enrollment_token_secret_name = "flatpay-enrollment"
  }

  expect_failures = [var.enrollment_token_secret_name]
}

run "privileged_with_kata" {
  command = plan

  variables {
    enrollment_token_secret_name = "flatpay-enrollment"
    privilege                    = "privileged"
    runtime_class_name           = "kata-qemu"
    state_volume_mode            = "Block"
  }

  assert {
    condition     = kubernetes_namespace_v1.this[0].metadata[0].labels["pod-security.kubernetes.io/enforce"] == "privileged"
    error_message = "A privileged runtime's namespace must allow privileged pods."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).runtimeClassName == "kata-qemu" && yamldecode(helm_release.this.values[1]).persistence.volumeMode == "Block"
    error_message = "runtimeClassName and volumeMode must reach the chart."
  }

  assert {
    condition     = contains(output.egress_hosts, "ghcr.io")
    error_message = "The sudo image comes from GHCR by default."
  }
}

run "sudo_mode_namespace_level" {
  command = plan

  variables {
    enrollment_token_secret_name = "flatpay-enrollment"
    privilege                    = "sudo"
  }

  assert {
    condition     = kubernetes_namespace_v1.this[0].metadata[0].labels["pod-security.kubernetes.io/enforce"] == "baseline"
    error_message = "A sudo runtime's namespace must enforce baseline."
  }
}
