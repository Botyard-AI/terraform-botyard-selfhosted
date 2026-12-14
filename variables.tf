################################################################################
# Release and chart
################################################################################

variable "release_name" {
  description = "Helm release name. Also the name of the StatefulSet, its service account (unless `service_account_name` is set) and the prefix of every object the chart creates: the module sets the chart's `fullnameOverride` to it, so names never depend on the chart's naming rules. Changing it after enrollment changes the workload-identity subject, or orphans the enrolled volume in token mode."
  type        = string
  default     = "botyard-runtime"

  validation {
    # The StatefulSet controller appends "-<10-char hash>" to the name in the
    # controller-revision-hash label, which is capped at 63 characters.
    condition     = can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.release_name)) && length(var.release_name) <= 52
    error_message = "release_name must be a DNS-1123 label (lower-case letters, digits and '-', starting and ending with an alphanumeric) of at most 52 characters."
  }
}

variable "namespace" {
  description = "Kubernetes namespace for the runtime. Run one bot per namespace or give each release its own `release_name`."
  type        = string
  default     = "botyard"

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.namespace)) && length(var.namespace) <= 63
    error_message = "namespace must be a DNS-1123 label of at most 63 characters."
  }
}

variable "create_namespace" {
  description = "Create the namespace. When false, the namespace must already exist and its Pod Security admission level must allow the chosen `privilege` mode (restricted, baseline or privileged)."
  type        = bool
  default     = true
}

variable "namespace_labels" {
  description = "Extra labels for the namespace when `create_namespace` is true. The module sets the `pod-security.kubernetes.io/*` labels itself when `namespace_pod_security_labels` is true."
  type        = map(string)
  default     = {}
}

variable "namespace_pod_security_labels" {
  description = "Label the created namespace with the Pod Security admission level the `privilege` mode needs (`enforce`, `audit` and `warn`): `restricted` for locked, `baseline` for sudo, `privileged` for privileged."
  type        = bool
  default     = true
}

variable "chart_version" {
  description = "Exact version of the `botyard-runtime-selfhosted` chart to install, for example `2.0.335`. Every runtime release publishes the chart and both images at the same version. Verify it with cosign before you pin it (see the README). Workload identity needs a chart newer than 2.0.335."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.chart_version))
    error_message = "chart_version must be an exact released version such as 2.0.335 (no leading 'v', no range)."
  }
}

variable "chart_repository" {
  description = "Helm repository that serves the chart. The default is Botyard's public OCI registry on GHCR. Point it at a mirror (for example ECR) after copying the chart and its cosign signature there."
  type        = string
  default     = "oci://ghcr.io/botyard-ai/charts"

  validation {
    condition     = can(regex("^(oci|https)://", var.chart_repository))
    error_message = "chart_repository must be an oci:// or https:// URL."
  }
}

variable "helm_wait" {
  description = "Wait for the pod to become Ready before marking the release successful. The chart sets no probes, so Ready means the container started, not that the bot connected to Botyard; follow the pod's log for `connected to the Botyard runtime gateway`."
  type        = bool
  default     = false
}

variable "helm_timeout" {
  description = "Seconds Helm waits for the release operation."
  type        = number
  default     = 300

  validation {
    condition     = var.helm_timeout > 0
    error_message = "helm_timeout must be positive."
  }
}

################################################################################
# Image
################################################################################

variable "image" {
  description = <<-EOT
    Runtime image overrides. All optional:
    - `digest`: pull by digest (`sha256:...`). Recommended, together with `cosign verify`. It pins whichever repository the privilege mode selects, so take the digest of that image (`runtime-selfhosted` for locked, `runtime-selfhosted-sudo` for sudo and privileged).
    - `tag`: defaults to the chart's appVersion. Ignored when `digest` is set.
    - `repository` / `sudo_repository`: the locked and the sudo image, for a mirror.
    - `pull_policy`: defaults to `IfNotPresent`.
  EOT
  type = object({
    digest          = optional(string)
    tag             = optional(string)
    repository      = optional(string)
    sudo_repository = optional(string)
    pull_policy     = optional(string, "IfNotPresent")
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.image.digest == null || can(regex("^sha256:[0-9a-f]{64}$", var.image.digest))
    error_message = "image.digest must be sha256:<64 lower-case hex characters>."
  }

  validation {
    condition     = contains(["Always", "IfNotPresent", "Never"], var.image.pull_policy)
    error_message = "image.pull_policy must be Always, IfNotPresent or Never."
  }
}

variable "image_pull_secrets" {
  description = "Names of existing image pull Secrets in the namespace, for a private mirror. The public GHCR images need none."
  type        = list(string)
  default     = []
  nullable    = false
}

################################################################################
# Privilege and placement
################################################################################

variable "privilege" {
  description = <<-EOT
    How much the bot may do on its own machine:
    - `locked` (default): no sudo, read-only root filesystem, Pod Security `restricted`.
    - `sudo`: the sudo image as uid 10001 with privilege escalation; system changes last until the container restarts. Pod Security `baseline`.
    - `privileged`: a privileged container whose system changes persist on the volume. Pod Security `privileged`. Needs `runtime_class_name` (for example Kata) or `dedicated_nodes = true`, and cannot be combined with workload identity yet.

    In sudo and privileged modes the bot is root on its pod. Choose them only for bots you would trust with root there.
  EOT
  type        = string
  default     = "locked"

  validation {
    condition     = contains(["locked", "sudo", "privileged"], var.privilege)
    error_message = "privilege must be locked, sudo or privileged."
  }

  validation {
    condition     = var.privilege != "privileged" || var.runtime_class_name != null || var.dedicated_nodes
    error_message = "privilege = \"privileged\" runs a privileged container, which is root on its node: set runtime_class_name (for example a Kata class) or, if node_selector/tolerations/affinity pin the pod to nodes that run nothing else, set dedicated_nodes = true."
  }

  validation {
    condition     = !(var.privilege == "privileged" && var.enrollment_method == "workload_identity")
    error_message = "Workload identity cannot be combined with privilege = \"privileged\" yet: that mode runs every container as root, so the kubelet writes the token readable by root only. Use locked or sudo, or enrollment_method = \"token\"."
  }
}

variable "runtime_class_name" {
  description = "RuntimeClass for the pod, for example a Kata Containers class that gives the pod its own kernel. Null uses the cluster default."
  type        = string
  default     = null
}

variable "dedicated_nodes" {
  description = "Acknowledge that `node_selector`, `tolerations` and `affinity` pin the pod to nodes that run nothing else. Required for `privilege = \"privileged\"` without `runtime_class_name`."
  type        = bool
  default     = false
  nullable    = false
}

variable "node_selector" {
  description = "Node labels the pod must run on."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "tolerations" {
  description = "Pod tolerations, in Kubernetes field names (`key`, `operator`, `value`, `effect`, `tolerationSeconds`)."
  type = list(object({
    key               = optional(string)
    operator          = optional(string)
    value             = optional(string)
    effect            = optional(string)
    tolerationSeconds = optional(number)
  }))
  default  = []
  nullable = false
}

variable "affinity" {
  description = "Pod affinity, passed to the chart verbatim in Kubernetes field names (for example `{ nodeAffinity = { ... } }`)."
  type        = any
  default     = {}
  nullable    = false
}

variable "priority_class_name" {
  description = "PriorityClass for the pod."
  type        = string
  default     = null
}

################################################################################
# Enrollment
################################################################################

variable "enrollment_method" {
  description = <<-EOT
    How the runtime authenticates as the bot:
    - `workload_identity` (default): with the pod's projected Kubernetes service-account token. Nothing secret is minted or stored. The module registers the runtime's service account on the bot with `botyard_bot_workload_identity`, so the Botyard provider must be configured with a user's Owner key. Needs `bot_slug`, `oidc_issuer_url` (the cluster's OIDC issuer, which must be public; EKS, GKE and AKS issuers are public even for private clusters) and a chart newer than 2.0.335.
    - `token`: with a single-use enrollment token, from `enrollment_token` or an existing Secret (`enrollment_token_secret_name`). The token is spent on first start and the device key then lives on the state volume.
    A bot uses one or the other, never both: Botyard refuses a workload identity on a bot that has an enrolled device.
  EOT
  type        = string
  default     = "workload_identity"

  validation {
    condition     = contains(["workload_identity", "token"], var.enrollment_method)
    error_message = "enrollment_method must be workload_identity or token."
  }

  validation {
    # Chart 2.0.335 and earlier have no workloadIdentity values, and the chart
    # has no values schema, so Helm would drop them silently and install a pod
    # that never enrolls. try(): a malformed chart_version is reported by its
    # own validation, not twice.
    condition = var.enrollment_method != "workload_identity" || try(
      tonumber(split(".", var.chart_version)[0]) > 2 || (
        tonumber(split(".", var.chart_version)[0]) == 2 && (
          tonumber(split(".", var.chart_version)[1]) > 0 || tonumber(split(".", var.chart_version)[2]) > 335
        )
      ),
      true
    )
    error_message = "Workload identity needs a chart newer than 2.0.335: earlier charts ignore the workloadIdentity values and the pod would never enroll. Raise chart_version, or use enrollment_method = \"token\" on this chart."
  }
}

variable "bot_slug" {
  description = "Slug of the self-hosted Botyard-native bot (for example `botyard_bot.this.slug`). Required with workload identity: the module registers the runtime's service account on this bot with `botyard_bot_workload_identity`. Not used with token enrollment."
  type        = string
  default     = null

  validation {
    condition     = var.bot_slug == null ? true : length(trimspace(var.bot_slug)) > 0 && trimspace(var.bot_slug) == var.bot_slug
    error_message = "bot_slug must be the bot's slug, non-blank and without surrounding spaces."
  }

  validation {
    condition     = var.enrollment_method != "workload_identity" || var.bot_slug != null
    error_message = "bot_slug is required when enrollment_method = \"workload_identity\". Set it to the bot's slug, for example botyard_bot.this.slug."
  }
}

variable "oidc_issuer_url" {
  description = "The cluster's OIDC issuer URL, registered unchanged as the identity's `issuer`. Required with workload identity. On EKS: `data.aws_eks_cluster.this.identity[0].oidc[0].issuer`. Botyard compares it exactly against the token's `iss` claim, so do not add or strip a trailing slash. Not used by the chart."
  type        = string
  default     = null

  validation {
    condition     = var.oidc_issuer_url == null || can(regex("^https://[^/?#@\\s]+(/[^?#\\s]*)?$", var.oidc_issuer_url))
    error_message = "oidc_issuer_url must be an https:// URL without query, fragment or credentials."
  }

  validation {
    condition     = var.enrollment_method != "workload_identity" || var.oidc_issuer_url != null
    error_message = "oidc_issuer_url is required when enrollment_method = \"workload_identity\". Set it to the cluster's OIDC issuer."
  }
}

variable "workload_identity_audience" {
  description = "Audience of the projected token, which must equal the audience registered on the bot. It must not be an audience your Kubernetes API server (`--api-audiences`) or any other service accepts: a token with an accepted audience is a credential there."
  type        = string
  default     = "botyard"
  nullable    = false

  validation {
    condition     = trimspace(var.workload_identity_audience) == var.workload_identity_audience && length(var.workload_identity_audience) > 0 && length(var.workload_identity_audience) <= 255
    error_message = "workload_identity_audience must be a non-blank string of at most 255 characters without surrounding spaces."
  }

  validation {
    # The chart's reservedAudiences list.
    condition = !contains([
      "https://kubernetes.default.svc",
      "https://kubernetes.default.svc.cluster.local",
      "kubernetes.default.svc",
      "kubernetes.default.svc.cluster.local",
      "kubernetes",
      "sts.amazonaws.com",
      "api://AzureADTokenExchange",
    ], var.workload_identity_audience)
    error_message = "workload_identity_audience is an audience the Kubernetes API or a cloud token exchange accepts; a token with it would be a credential there. Use one no other service accepts (default botyard)."
  }
}

variable "enrollment_token" {
  description = "Single-use enrollment token, for `enrollment_method = \"token\"`. The module stores it in a Kubernetes Secret, not in the Helm release. It is spent on first start and inert afterwards, but it is still kept in Terraform state: prefer `enrollment_token_secret_name` with a Secret created outside Terraform (for example by an external secret store)."
  type        = string
  default     = null
  sensitive   = true
}

variable "enrollment_token_secret_name" {
  description = "Name of an existing Secret in the namespace that holds the enrollment token, for `enrollment_method = \"token\"`. Mutually exclusive with `enrollment_token`."
  type        = string
  default     = null

  validation {
    condition = var.enrollment_method == "token" ? (
      (var.enrollment_token_secret_name != null) != nonsensitive(var.enrollment_token != null)
      ) : (
      var.enrollment_token_secret_name == null && nonsensitive(var.enrollment_token == null) && var.device_label == null
    )
    error_message = "With enrollment_method = \"token\", set exactly one of enrollment_token and enrollment_token_secret_name. With workload identity, set none of enrollment_token, enrollment_token_secret_name and device_label (one credential per bot)."
  }
}

variable "enrollment_token_secret_key" {
  description = "Key inside `enrollment_token_secret_name` that holds the token."
  type        = string
  default     = "token"
  nullable    = false
}

variable "device_label" {
  description = "How the device appears in Botyard, with `enrollment_method = \"token\"`. Defaults to the pod name."
  type        = string
  default     = null
}

variable "service_account_name" {
  description = "Name of the dedicated ServiceAccount the chart creates for the runtime. Defaults to `release_name`. With workload identity Botyard trusts this account, so keep every other workload off it. Renaming it changes the workload-identity subject."
  type        = string
  default     = null

  validation {
    condition     = var.service_account_name == null || (can(regex("^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$", var.service_account_name)) && try(length(var.service_account_name), 0) <= 253 && var.service_account_name != "default")
    error_message = "service_account_name must be a DNS-1123 subdomain and must not be \"default\": Botyard would trust every pod that runs as the namespace's default account."
  }
}

variable "service_account_annotations" {
  description = "Annotations for the runtime's ServiceAccount."
  type        = map(string)
  default     = {}
  nullable    = false
}

################################################################################
# Host policy (operator ceiling)
################################################################################

variable "host_policy" {
  description = <<-EOT
    The machine's local host-capability policy (`BOTYARD_HOST_POLICY`): the ceiling for what the bot may do on this pod. The effective policy is what Botyard requests (`botyard_bot.native_config.host_policy`) intersected with this. Null disables every host tool, which is the daemon's default.
    - `enabled`: daemon operations (`read`, `write`, `patch`, `exec`, `process_status`, `process_cancel`, `sudo_exec`, `service_*`). Empty means none.
    - `root`: the file tools' root. Required when anything is enabled. Must be a canonical path on the state volume (`/var/lib/botyard/...`) or under `/tmp/`, and never in or above the daemon state directory `/var/lib/botyard/state`. The chart creates it. It bounds the file tools only; `exec` runs as the same uid and can read the state directory.
    - `service_owner`, `allow_sudo`, `sudo_executables`, `child_oom_score_adj`: as in the daemon's policy format.
    - `browser`: the daemon's browser block, passed through verbatim in the daemon's JSON field names.
    Changing it rolls the pod.
  EOT
  type = object({
    enabled             = optional(set(string), [])
    root                = optional(string)
    service_owner       = optional(string)
    allow_sudo          = optional(bool)
    sudo_executables    = optional(set(string))
    child_oom_score_adj = optional(number)
    browser             = optional(any)
  })
  default = null

  validation {
    condition = var.host_policy == null || alltrue([
      for op in try(var.host_policy.enabled, []) : contains([
        "read", "write", "patch", "exec", "process_status", "process_cancel", "sudo_exec",
        "service_register", "service_start", "service_stop", "service_restart",
        "service_status", "service_list", "service_logs", "service_unregister",
      ], op)
    ])
    error_message = "host_policy.enabled may only contain read, write, patch, exec, process_status, process_cancel, sudo_exec, service_register, service_start, service_stop, service_restart, service_status, service_list, service_logs and service_unregister."
  }

  validation {
    condition     = var.host_policy == null || try(length(var.host_policy.enabled), 0) == 0 || try(var.host_policy.root, null) != null
    error_message = "host_policy.root is required whenever host_policy.enabled is not empty: botyardd refuses to start without a file root."
  }

  validation {
    condition = var.host_policy == null || try(var.host_policy.root, null) == null || (
      can(regex("^/(var/lib/botyard|tmp)/[^/]", var.host_policy.root)) &&
      !can(regex("(^|/)\\.{1,2}(/|$)|//", var.host_policy.root)) &&
      !can(regex("^/var/lib/botyard/state(/|$)", var.host_policy.root))
    )
    error_message = "host_policy.root must be a canonical absolute path (no '//', '.' or '..' segments) on the state volume (/var/lib/botyard/...) or under /tmp/, and must not be or sit inside the daemon state directory /var/lib/botyard/state, which holds the device key. Use for example /var/lib/botyard/workspaces."
  }

  validation {
    condition     = contains(["unset", "native", "disabled"], coalesce(try(var.host_policy.service_owner, null), "unset"))
    error_message = "host_policy.service_owner must be native or disabled."
  }

  validation {
    # Conditionals, not ||: Terraform before 1.12 evaluates both sides of ||.
    condition     = try(var.host_policy.child_oom_score_adj, null) == null ? true : (var.host_policy.child_oom_score_adj >= 1 && var.host_policy.child_oom_score_adj <= 1000)
    error_message = "host_policy.child_oom_score_adj must be between 1 and 1000."
  }

  validation {
    condition     = var.host_policy == null || var.host_policy_config_map == null
    error_message = "Set host_policy or host_policy_config_map, not both."
  }
}

variable "host_policy_config_map" {
  description = "An existing ConfigMap that holds the host policy JSON, instead of `host_policy`. The chart cannot read it, so its `root` directory must already exist on the volume."
  type = object({
    name = string
    key  = optional(string, "policy.json")
  })
  default = null
}

variable "host_tool_audit" {
  description = "Write one JSON audit line per host-tool call to stdout (`BOTYARD_HOST_TOOL_AUDIT`). Lines start with `{\"botyard_audit\":\"host_tool\"`; route them to your log pipeline."
  type        = bool
  default     = true
  nullable    = false
}

################################################################################
# Network: proxy, CA, NetworkPolicy
################################################################################

variable "proxy_url" {
  description = "Credential-less HTTP CONNECT proxy, `http://HOST[:PORT]`, for example `http://proxy.corp.example:3128`. botyardd accepts only `http://` proxies. For a proxy that needs credentials use `proxy_existing_secret`."
  type        = string
  default     = null

  validation {
    # The chart's validateProxyUrl rule, simplified: http://, a real host
    # (DNS name, optionally absolute, or bracketed IPv6), an optional port of
    # 1-65535, no credentials and no path beyond a trailing '/'. The chart
    # re-checks it at render time with the exact rule.
    condition = var.proxy_url == null || (
      can(regex("^http://(\\[[0-9A-Fa-f.]*:[0-9A-Fa-f:.]*\\]|[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?\\.?)(:[0-9]{1,5})?/?$", var.proxy_url)) &&
      try(tonumber(regex(":([0-9]{1,5})/?$", var.proxy_url)[0]), 1) >= 1 &&
      try(tonumber(regex(":([0-9]{1,5})/?$", var.proxy_url)[0]), 1) <= 65535
    )
    error_message = "proxy_url must be http://HOST[:PORT] with a real host (bracketed IPv6 allowed), a port of 1-65535 or none, no user:pass@ (use proxy_existing_secret) and no path."
  }

  validation {
    condition     = var.proxy_url == null || var.proxy_existing_secret == null
    error_message = "Set proxy_url or proxy_existing_secret, not both."
  }
}

variable "proxy_existing_secret" {
  description = "An existing Secret holding the proxy URL (`HTTPS_PROXY`), for proxies that need credentials. Neither Terraform nor the chart can check its value: a bad URL shows up as a crashlooping pod whose log names `HTTPS_PROXY`."
  type = object({
    name = string
    key  = optional(string, "HTTPS_PROXY")
  })
  default = null
}

variable "no_proxy" {
  description = "`NO_PROXY`: comma-separated domains, `.suffix`es, IPs, CIDRs or `*`, dialled directly. Must not cover `botyard.io` when direct egress is blocked."
  type        = string
  default     = ""
  nullable    = false
}

variable "extra_ca_bundle_pem" {
  description = "PEM bundle of extra trust anchors, added to the built-in roots (for example a TLS-inspecting corporate proxy's CA). The module stores it in a ConfigMap named `<release_name>-extra-ca`. A bundle the runtime cannot parse stops it from starting."
  type        = string
  default     = null

  validation {
    condition     = var.extra_ca_bundle_pem == null || can(regex("-----BEGIN CERTIFICATE-----", var.extra_ca_bundle_pem))
    error_message = "extra_ca_bundle_pem must contain at least one PEM certificate (-----BEGIN CERTIFICATE-----)."
  }

  validation {
    condition     = var.extra_ca_bundle_pem == null || var.extra_ca_bundle_existing == null
    error_message = "Set extra_ca_bundle_pem or extra_ca_bundle_existing, not both."
  }
}

variable "extra_ca_bundle_existing" {
  description = "An existing ConfigMap or Secret in the namespace that holds the extra CA bundle, instead of `extra_ca_bundle_pem`."
  type = object({
    kind = string
    name = string
    key  = optional(string, "ca.pem")
  })
  default = null

  validation {
    condition     = var.extra_ca_bundle_existing == null || contains(["ConfigMap", "Secret"], try(var.extra_ca_bundle_existing.kind, ""))
    error_message = "extra_ca_bundle_existing.kind must be ConfigMap or Secret."
  }
}

variable "network_policy" {
  description = "Egress-only NetworkPolicy: DNS plus TCP 443 (to `egress_cidrs`, or anywhere when empty), plus `extra_egress_ports` such as your proxy's port. It allows no ingress. It filters by IP, not hostname, and only works if your CNI enforces NetworkPolicy (on EKS, enable it in the VPC CNI)."
  type = object({
    enabled      = optional(bool, false)
    egress_cidrs = optional(list(string), [])
    extra_egress_ports = optional(list(object({
      port     = number
      protocol = optional(string, "TCP")
    })), [])
  })
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for c in var.network_policy.egress_cidrs : can(cidrhost(c, 0))])
    error_message = "network_policy.egress_cidrs must be CIDR blocks."
  }
}

################################################################################
# Storage and resources
################################################################################

variable "state_volume_size" {
  description = "Size of the state volume (`/var/lib/botyard`): the bot's home and daemon state, and in token mode the device key."
  type        = string
  default     = "10Gi"
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]+(\\.[0-9]+)?(Ki|Mi|Gi|Ti|Pi|Ei|k|M|G|T|P|E)?$", var.state_volume_size))
    error_message = "state_volume_size must be a Kubernetes quantity such as 10Gi."
  }
}

variable "state_volume_storage_class" {
  description = "StorageClass of the state volume. Null uses the cluster default. Use an encrypted class: in token mode the volume holds the device key."
  type        = string
  default     = null
}

variable "state_volume_existing_claim" {
  description = "Existing ReadWriteOnce PVC to use instead of creating one, for example to restore a device after re-creating the release."
  type        = string
  default     = null
}

variable "state_volume_mode" {
  description = "`Filesystem` (default) or `Block`. Block requires `privilege = \"privileged\"`; it is the Kata path. It cannot change on an existing claim."
  type        = string
  default     = "Filesystem"
  nullable    = false

  validation {
    condition     = contains(["Filesystem", "Block"], var.state_volume_mode)
    error_message = "state_volume_mode must be Filesystem or Block."
  }

  validation {
    condition     = var.state_volume_mode != "Block" || var.privilege == "privileged"
    error_message = "state_volume_mode = \"Block\" requires privilege = \"privileged\": only its boot can format and mount a block device."
  }
}

variable "state_volume_annotations" {
  description = "Annotations for the state volume's PVC."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "tmp_size_limit" {
  description = "Size limit of the `/tmp` scratch volume (locked and sudo modes)."
  type        = string
  default     = "1Gi"
  nullable    = false
}

variable "resources" {
  description = "Container resources, in Kubernetes form."
  type = object({
    requests = optional(map(string), {})
    limits   = optional(map(string), {})
  })
  default = {
    requests = { cpu = "250m", memory = "512Mi" }
    limits   = { memory = "2Gi" }
  }
  nullable = false
}

################################################################################
# Pod extras
################################################################################

variable "pod_annotations" {
  description = "Extra pod annotations."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "pod_labels" {
  description = "Extra pod labels. The chart refuses keys it sets itself (`app.kubernetes.io/*`, `helm.sh/chart`)."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "termination_grace_period_seconds" {
  description = "Seconds botyardd gets to finish in-flight work after SIGTERM."
  type        = number
  default     = 60
  nullable    = false
}

variable "extra_env" {
  description = "Extra non-secret environment variables. Variables the chart or this module own (for example `BOTYARD_HOST_POLICY`, `HTTPS_PROXY`, `BOTYARD_EXTRA_CA_BUNDLE`, `BOTYARD_HOST_TOOL_AUDIT`) are refused: use the dedicated input."
  type = list(object({
    name  = string
    value = string
  }))
  default  = []
  nullable = false

  validation {
    condition = alltrue([for e in var.extra_env : !contains([
      "BOTYARD_HOME", "HOME", "BOTYARD_HOST_POLICY", "BOTYARD_ENROLLMENT_TOKEN", "BOTYARD_DEVICE_LABEL",
      "HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy", "NO_PROXY", "no_proxy",
      "BOTYARD_EXTRA_CA_BUNDLE", "SPIFFE_ENDPOINT_SOCKET", "BOTYARD_IDENTITY_BROKER_URL",
      "BOTYARD_IDENTITY_BROKER_TOKEN_PATH", "BOTYARD_HOSTING_TYPE", "BOTYARD_WORKLOAD_TOKEN_PATH", "BOTYARD_BOT_ID",
      "BOTYARD_WORKLOAD_SESSION_DIR", "BOTYARD_DURABLE_ROOT", "BOTYARD_DURABLE_ROOT_FORMAT",
      "BOTYARD_DURABLE_ROOT_PHASE", "BOTYARD_DURABLE_ROOT_DEVICE", "BOTYARD_ENROLL_ONLY", "BOTYARD_HOST_TOOL_ROOT",
      "BOTYARD_UID", "BOTYARDD", "TINI", "BOTYARD_HOST_TOOL_AUDIT",
    ], e.name)])
    error_message = "extra_env sets a variable the chart or this module owns. Use the dedicated input (host_policy, proxy_url, extra_ca_bundle_pem, host_tool_audit, enrollment_*)."
  }
}

variable "extra_values" {
  description = "Escape hatch for chart keys this module does not model, such as keys a newer chart adds. Keys the module sets itself (every key in the chart's values today except `nameOverride`) are refused at plan time: use the dedicated input."
  type        = any
  default     = {}
  nullable    = false
}
