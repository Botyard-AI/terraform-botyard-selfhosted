locals {
  chart_name = "botyard-runtime-selfhosted"

  # The module pins the chart's names so they never depend on the chart's
  # naming rules: fullnameOverride makes the StatefulSet, the pod, the PVC and
  # (by default) the ServiceAccount derive from release_name alone. That keeps
  # the workload-identity subject computable before the release exists.
  fullname             = var.release_name
  service_account_name = coalesce(var.service_account_name, var.release_name)
  statefulset_name     = local.fullname
  pod_name             = "${local.fullname}-0"
  state_volume_claim   = coalesce(var.state_volume_existing_claim, "state-${local.fullname}-0")

  namespace = var.create_namespace ? kubernetes_namespace_v1.this[0].metadata[0].name : var.namespace

  workload_identity = var.enrollment_method == "workload_identity"

  # What the pod's projected token carries, field for field. From inputs only
  # (not local.namespace), so it is known at plan time.
  workload_identity_tuple = {
    issuer   = var.oidc_issuer_url
    subject  = "system:serviceaccount:${var.namespace}:${local.service_account_name}"
    audience = var.workload_identity_audience
  }

  # Pod Security admission level each privilege mode needs.
  pod_security_level = {
    locked     = "restricted"
    sudo       = "baseline"
    privileged = "privileged"
  }[var.privilege]

  # Token enrollment: the module's own Secret when it is given the token,
  # otherwise the operator's existing Secret. The token itself is never a
  # Helm value, so it stays out of the release history Helm keeps in the
  # cluster.
  create_enrollment_secret = var.enrollment_method == "token" && nonsensitive(var.enrollment_token != null)
  enrollment_secret_name = (
    local.create_enrollment_secret ? kubernetes_secret_v1.enrollment[0].metadata[0].name :
    var.enrollment_method == "token" ? var.enrollment_token_secret_name : ""
  )
  enrollment_secret_key = local.create_enrollment_secret ? "token" : var.enrollment_token_secret_key

  create_ca_config_map = var.extra_ca_bundle_pem != null
  ca_config_map_name = (
    local.create_ca_config_map ? kubernetes_config_map_v1.extra_ca[0].metadata[0].name :
    try(var.extra_ca_bundle_existing.kind, "") == "ConfigMap" ? var.extra_ca_bundle_existing.name : ""
  )
  ca_secret_name = try(var.extra_ca_bundle_existing.kind, "") == "Secret" ? var.extra_ca_bundle_existing.name : ""
  ca_key         = local.create_ca_config_map ? "ca.pem" : try(var.extra_ca_bundle_existing.key, "ca.pem")

  # The host policy as the daemon's BOTYARD_HOST_POLICY JSON (proto
  # botyard.runtime.native.v1.HostPolicy, snake_case field names). Unset
  # fields are dropped rather than sent as null, and sets become sorted lists
  # so the rendered JSON, and so the pod's checksum annotation, is stable.
  host_policy = {
    for k, v in {
      enabled             = try(sort(tolist(var.host_policy.enabled)), null)
      root                = try(var.host_policy.root, null)
      service_owner       = try(var.host_policy.service_owner, null)
      allow_sudo          = try(var.host_policy.allow_sudo, null)
      sudo_executables    = try(sort(tolist(var.host_policy.sudo_executables)), null)
      child_oom_score_adj = try(var.host_policy.child_oom_score_adj, null)
      browser             = try(var.host_policy.browser, null)
    } : k => v if v != null
  }

  host_tool_audit_env = [{ name = "BOTYARD_HOST_TOOL_AUDIT", value = var.host_tool_audit ? "on" : "off" }]

  # Chart values the module owns. Every key is set explicitly, with "" rather
  # than null for "unset": a null in a Helm values file deletes the chart's
  # default instead of leaving it alone.
  values = {
    fullnameOverride = local.fullname

    privilege        = var.privilege
    runtimeClassName = (var.runtime_class_name == null ? "" : var.runtime_class_name)
    isolation = {
      dedicatedNodes = var.dedicated_nodes
    }

    image = merge(
      {
        tag        = (var.image.tag == null ? "" : var.image.tag)
        digest     = (var.image.digest == null ? "" : var.image.digest)
        pullPolicy = var.image.pull_policy
      },
      var.image.repository == null ? {} : { repository = var.image.repository },
      var.image.sudo_repository == null ? {} : { sudoRepository = var.image.sudo_repository },
    )
    imagePullSecrets = [for s in var.image_pull_secrets : { name = s }]

    enrollment = {
      existingSecret = local.enrollment_secret_name
      secretKey      = local.enrollment_secret_key
      token          = ""
      deviceLabel    = var.enrollment_method == "token" ? (var.device_label == null ? "" : var.device_label) : ""
    }
    workloadIdentity = {
      enabled  = local.workload_identity
      botId    = local.workload_identity ? botyard_bot_workload_identity.this[0].bot_id : ""
      audience = var.workload_identity_audience
    }

    hostPolicy = local.host_policy
    hostPolicyConfigMap = {
      name = try(var.host_policy_config_map.name, "")
      key  = try(var.host_policy_config_map.key, "policy.json")
    }

    proxy = {
      url            = (var.proxy_url == null ? "" : var.proxy_url)
      existingSecret = try(var.proxy_existing_secret.name, "")
      secretKey      = try(var.proxy_existing_secret.key, "HTTPS_PROXY")
      noProxy        = var.no_proxy
    }
    extraCABundle = {
      configMapName = local.ca_config_map_name
      secretName    = local.ca_secret_name
      key           = local.ca_key
    }

    persistence = {
      existingClaim    = (var.state_volume_existing_claim == null ? "" : var.state_volume_existing_claim)
      storageClassName = (var.state_volume_storage_class == null ? "" : var.state_volume_storage_class)
      size             = var.state_volume_size
      annotations      = var.state_volume_annotations
      volumeMode       = var.state_volume_mode
    }
    tmp = {
      sizeLimit = var.tmp_size_limit
    }
    resources = var.resources

    networkPolicy = {
      enabled          = var.network_policy.enabled
      egressCIDRs      = var.network_policy.egress_cidrs
      extraEgressPorts = var.network_policy.extra_egress_ports
    }

    serviceAccount = {
      create      = true
      name        = local.service_account_name
      annotations = var.service_account_annotations
    }

    podAnnotations    = var.pod_annotations
    podLabels         = var.pod_labels
    nodeSelector      = var.node_selector
    tolerations       = [for t in var.tolerations : { for k, v in t : k => v if v != null }]
    affinity          = var.affinity
    priorityClassName = (var.priority_class_name == null ? "" : var.priority_class_name)

    terminationGracePeriodSeconds = var.termination_grace_period_seconds
    extraEnv                      = concat(local.host_tool_audit_env, var.extra_env)
  }

  # Where the runtime connects. Keep in step with the self-hosted overview in
  # the Botyard docs ("Network egress").
  pulls_from_ghcr = anytrue([
    startswith(var.chart_repository, "oci://ghcr.io/"),
    var.image.repository == null || startswith(coalesce(var.image.repository, "ghcr.io/"), "ghcr.io/"),
    var.privilege != "locked" && (var.image.sudo_repository == null || startswith(coalesce(var.image.sudo_repository, "ghcr.io/"), "ghcr.io/")),
  ])
  egress_checklist = concat(
    [
      { host = "api.botyard.io", port = 443, purpose = "Enrollment and session setup (HTTPS)" },
      { host = "runtime.botyard.io", port = 443, purpose = "The runtime's live connection (WSS): chat, tools, model calls and secret leases" },
      { host = "hel1.your-objectstorage.com", port = 443, purpose = "File transfers through presigned object-storage URLs" },
      { host = "botyard-api.hel1.your-objectstorage.com", port = 443, purpose = "File transfers through presigned object-storage URLs" },
    ],
    local.pulls_from_ghcr ? [
      { host = "ghcr.io", port = 443, purpose = "Pulling the chart and the runtime image (by the cluster, not the pod)" },
    ] : [],
  )

  # Top-level chart keys the module sets; extra_values may not touch them.
  owned_value_keys = keys(local.values)
}

resource "kubernetes_namespace_v1" "this" {
  count = var.create_namespace ? 1 : 0

  metadata {
    name = var.namespace
    labels = merge(
      var.namespace_labels,
      var.namespace_pod_security_labels ? {
        "pod-security.kubernetes.io/enforce" = local.pod_security_level
        "pod-security.kubernetes.io/audit"   = local.pod_security_level
        "pod-security.kubernetes.io/warn"    = local.pod_security_level
      } : {},
    )
  }
}

resource "kubernetes_secret_v1" "enrollment" {
  count = local.create_enrollment_secret ? 1 : 0

  metadata {
    name      = "${var.release_name}-enrollment"
    namespace = local.namespace
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/part-of"    = var.release_name
    }
  }

  type = "Opaque"
  data = {
    token = var.enrollment_token
  }
}

resource "kubernetes_config_map_v1" "extra_ca" {
  count = local.create_ca_config_map ? 1 : 0

  metadata {
    name      = "${var.release_name}-extra-ca"
    namespace = local.namespace
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/part-of"    = var.release_name
    }
  }

  data = {
    "ca.pem" = var.extra_ca_bundle_pem
  }
}

# Registers the runtime's service account as the bot's identity. The chart
# gets bot_id from it, so the install waits for the registration and the
# pod's first token exchange finds it.
resource "botyard_bot_workload_identity" "this" {
  count = local.workload_identity ? 1 : 0

  bot_slug = var.bot_slug
  issuer   = local.workload_identity_tuple.issuer
  subject  = local.workload_identity_tuple.subject
  audience = local.workload_identity_tuple.audience

  # Every argument forces replacement, because the API has no update.
  # Register the new identity before revoking the old one, so a rename of the
  # namespace, service account or audience does not cut the running bot off.
  # Hardcoded on purpose: callers cannot set lifecycle on a module's resources.
  lifecycle {
    create_before_destroy = true
  }
}

resource "helm_release" "this" {
  name       = var.release_name
  namespace  = local.namespace
  repository = var.chart_repository
  chart      = local.chart_name
  version    = var.chart_version

  # The namespace is created above (or exists already), with the Pod
  # Security labels the privilege mode needs.
  create_namespace = false

  # extra_values first, the module's values last: Helm merges values files in
  # order, and the precondition below keeps the two from overlapping.
  values = [
    yamlencode(var.extra_values),
    yamlencode(local.values),
  ]

  wait        = var.helm_wait
  timeout     = var.helm_timeout
  max_history = 10

  lifecycle {
    precondition {
      condition     = length(setintersection(keys(var.extra_values), local.owned_value_keys)) == 0
      error_message = "extra_values sets chart keys this module owns (${join(", ", sort(setintersection(keys(var.extra_values), local.owned_value_keys)))}). Use the dedicated inputs instead."
    }
  }
}

################################################################################
# Advisory checks: valid configurations that probably do not do what was meant.
################################################################################

check "sudo_needs_sudo_image" {
  assert {
    condition = var.privilege != "locked" || var.host_policy == null || !(
      try(var.host_policy.allow_sudo, false) == true || contains(try(tolist(var.host_policy.enabled), []), "sudo_exec")
    )
    error_message = "host_policy allows sudo (allow_sudo or sudo_exec), but privilege = \"locked\" runs the image without sudo, so every sudo call will fail. Use privilege = \"sudo\" or drop sudo from the policy."
  }
}

check "network_policy_allows_proxy" {
  assert {
    condition = !var.network_policy.enabled || var.proxy_url == null || contains(
      concat([443], [for p in var.network_policy.extra_egress_ports : p.port]),
      try(tonumber(regex(":([0-9]{1,5})/?$", var.proxy_url)[0]), 80),
    )
    error_message = "network_policy is enabled and proxy_url uses a port other than 443 that network_policy.extra_egress_ports does not open: the runtime will not reach its proxy. Add the proxy's port to extra_egress_ports."
  }
}
