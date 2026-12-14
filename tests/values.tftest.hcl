# Host policy, network, storage and escape-hatch inputs. Mocked providers,
# plan only. Token mode on the published chart keeps these independent of the
# workload-identity chart gate.

mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "botyard" {}

variables {
  chart_version                = "2.0.335"
  enrollment_method            = "token"
  enrollment_token_secret_name = "enrollment"
}

run "host_policy_rendering" {
  command = plan

  variables {
    privilege = "sudo"
    host_policy = {
      enabled          = ["write", "read", "exec", "sudo_exec"]
      root             = "/var/lib/botyard/workspaces"
      allow_sudo       = true
      sudo_executables = ["/usr/bin/apt-get", "/usr/bin/apt"]
    }
  }

  assert {
    condition = yamldecode(helm_release.this.values[1]).hostPolicy == {
      enabled          = ["exec", "read", "sudo_exec", "write"]
      root             = "/var/lib/botyard/workspaces"
      allow_sudo       = true
      sudo_executables = ["/usr/bin/apt", "/usr/bin/apt-get"]
    }
    error_message = "hostPolicy must be sorted and carry no null fields."
  }
}

run "host_policy_root_required" {
  command = plan

  variables {
    host_policy = { enabled = ["read"] }
  }

  expect_failures = [var.host_policy]
}

run "host_policy_root_not_state_dir" {
  command = plan

  variables {
    host_policy = { enabled = ["read"], root = "/var/lib/botyard/state/keys" }
  }

  expect_failures = [var.host_policy]
}

run "host_policy_root_not_canonical" {
  command = plan

  variables {
    host_policy = { enabled = ["read"], root = "/var/lib/botyard/../etc" }
  }

  expect_failures = [var.host_policy]
}

run "host_policy_root_off_volume" {
  command = plan

  variables {
    host_policy = { enabled = ["read"], root = "/home/bot" }
  }

  expect_failures = [var.host_policy]
}

run "host_policy_unknown_operation" {
  command = plan

  variables {
    host_policy = { enabled = ["rm_rf"], root = "/tmp/work" }
  }

  expect_failures = [var.host_policy]
}

run "host_policy_exclusive_with_config_map" {
  command = plan

  variables {
    host_policy            = { enabled = ["read"], root = "/tmp/work" }
    host_policy_config_map = { name = "policy" }
  }

  expect_failures = [var.host_policy]
}

run "locked_sudo_policy_warns" {
  command = plan

  variables {
    host_policy = { enabled = ["sudo_exec"], root = "/tmp/work", allow_sudo = true }
  }

  expect_failures = [check.sudo_needs_sudo_image]
}

run "proxy_and_ca" {
  command = plan

  variables {
    proxy_url           = "http://proxy.corp.example:3128"
    no_proxy            = ".svc,.cluster.local,10.0.0.0/8"
    extra_ca_bundle_pem = "-----BEGIN CERTIFICATE-----\nMIIBexample\n-----END CERTIFICATE-----\n"
    network_policy = {
      enabled            = true
      extra_egress_ports = [{ port = 3128 }]
    }
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).proxy == { url = "http://proxy.corp.example:3128", existingSecret = "", secretKey = "HTTPS_PROXY", noProxy = ".svc,.cluster.local,10.0.0.0/8" }
    error_message = "proxy values are wrong."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).extraCABundle == { configMapName = "botyard-runtime-extra-ca", secretName = "", key = "ca.pem" }
    error_message = "extraCABundle must point at the module's ConfigMap."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).networkPolicy == { enabled = true, egressCIDRs = [], extraEgressPorts = [{ port = 3128, protocol = "TCP" }] }
    error_message = "networkPolicy values are wrong."
  }
}

run "proxy_port_blocked_by_network_policy_warns" {
  command = plan

  variables {
    proxy_url      = "http://proxy.corp.example:3128"
    network_policy = { enabled = true }
  }

  expect_failures = [check.network_policy_allows_proxy]
}

run "proxy_ipv6_and_trailing_slash" {
  command = plan

  variables {
    proxy_url = "http://[2001:db8::1]:3128/"
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).proxy.url == "http://[2001:db8::1]:3128/"
    error_message = "Bracketed IPv6 with a trailing slash is a valid proxy URL."
  }
}

run "proxy_refuses_credentials" {
  command = plan

  variables {
    proxy_url = "http://user:pass@proxy.corp.example:3128"
  }

  expect_failures = [var.proxy_url]
}

run "proxy_refuses_https" {
  command = plan

  variables {
    proxy_url = "https://proxy.corp.example:3128"
  }

  expect_failures = [var.proxy_url]
}

run "proxy_refuses_port_zero" {
  command = plan

  variables {
    proxy_url = "http://proxy.corp.example:0"
  }

  expect_failures = [var.proxy_url]
}

run "proxy_refuses_port_out_of_range" {
  command = plan

  variables {
    proxy_url = "http://proxy.corp.example:99999"
  }

  expect_failures = [var.proxy_url]
}

run "proxy_refuses_path" {
  command = plan

  variables {
    proxy_url = "http://proxy.corp.example:3128/path"
  }

  expect_failures = [var.proxy_url]
}

run "proxy_exclusive_with_secret" {
  command = plan

  variables {
    proxy_url             = "http://proxy.corp.example:3128"
    proxy_existing_secret = { name = "proxy" }
  }

  expect_failures = [var.proxy_url]
}

run "existing_ca_secret" {
  command = plan

  variables {
    extra_ca_bundle_existing = { kind = "Secret", name = "corp-ca", key = "bundle.pem" }
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).extraCABundle == { configMapName = "", secretName = "corp-ca", key = "bundle.pem" } && length(kubernetes_config_map_v1.extra_ca) == 0
    error_message = "An existing CA Secret must be referenced, not copied."
  }
}

run "storage_and_audit" {
  command = plan

  variables {
    state_volume_size          = "50Gi"
    state_volume_storage_class = "gp3-encrypted"
    host_tool_audit            = false
    extra_env                  = [{ name = "RUST_LOG", value = "info" }]
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).persistence == { existingClaim = "", storageClassName = "gp3-encrypted", size = "50Gi", annotations = {}, volumeMode = "Filesystem" }
    error_message = "persistence values are wrong."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).extraEnv == [{ name = "BOTYARD_HOST_TOOL_AUDIT", value = "off" }, { name = "RUST_LOG", value = "info" }]
    error_message = "Audit switch and extra_env must both reach the chart."
  }
}

run "block_requires_privileged" {
  command = plan

  variables {
    state_volume_mode = "Block"
  }

  expect_failures = [var.state_volume_mode]
}

run "privileged_requires_isolation" {
  command = plan

  variables {
    privilege = "privileged"
  }

  expect_failures = [var.privilege]
}

run "privileged_on_dedicated_nodes" {
  command = plan

  variables {
    privilege       = "privileged"
    dedicated_nodes = true
    node_selector   = { "botyard.io/dedicated" = "runtime" }
    tolerations     = [{ key = "botyard.io/dedicated", operator = "Equal", value = "runtime", effect = "NoSchedule" }]
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).isolation.dedicatedNodes && yamldecode(helm_release.this.values[1]).tolerations == [{ key = "botyard.io/dedicated", operator = "Equal", value = "runtime", effect = "NoSchedule" }]
    error_message = "Placement must reach the chart without null fields."
  }
}

run "extra_env_refuses_owned_names" {
  command = plan

  variables {
    extra_env = [{ name = "HTTPS_PROXY", value = "http://proxy:3128" }]
  }

  expect_failures = [var.extra_env]
}

run "extra_values_refuses_owned_keys" {
  command = plan

  variables {
    extra_values = { privilege = "privileged" }
  }

  expect_failures = [helm_release.this]
}

run "extra_values_passes_unowned_keys" {
  command = plan

  variables {
    extra_values = { nameOverride = "runtime" }
  }

  assert {
    condition     = yamldecode(helm_release.this.values[0]) == { nameOverride = "runtime" }
    error_message = "Unowned keys must reach the chart."
  }
}

run "mirrored_images_drop_ghcr" {
  command = plan

  variables {
    chart_repository = "oci://123456789012.dkr.ecr.eu-central-1.amazonaws.com/charts"
    image = {
      repository = "123456789012.dkr.ecr.eu-central-1.amazonaws.com/runtime-selfhosted"
      digest     = "sha256:0000000000000000000000000000000000000000000000000000000000000000"
    }
    image_pull_secrets = ["ecr"]
  }

  assert {
    condition     = !contains(output.egress_hosts, "ghcr.io")
    error_message = "A fully mirrored locked runtime does not need GHCR."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[1]).image.repository == "123456789012.dkr.ecr.eu-central-1.amazonaws.com/runtime-selfhosted" && !contains(keys(yamldecode(helm_release.this.values[1]).image), "sudoRepository") && yamldecode(helm_release.this.values[1]).imagePullSecrets == [{ name = "ecr" }]
    error_message = "Image overrides are wrong."
  }
}

run "chart_version_must_be_exact" {
  command = plan

  variables {
    chart_version = "~> 2.0"
  }

  expect_failures = [var.chart_version]
}

run "release_name_length" {
  command = plan

  variables {
    release_name = "a-very-long-release-name-that-exceeds-the-statefulset-limit"
  }

  expect_failures = [var.release_name]
}
