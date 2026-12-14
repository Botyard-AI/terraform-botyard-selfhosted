# terraform-botyard-selfhosted

Terraform module that runs a [Botyard](https://botyard.io) self-hosted bot runtime on your own Kubernetes cluster. It installs the `botyard-runtime-selfhosted` Helm chart from Botyard's public OCI registry, pinned to an exact version, and wires up what the chart leaves to you: the namespace and its Pod Security level, how the runtime enrolls, the host policy ceiling, proxy and CA settings, and the state volume.

A self-hosted bot keeps its tools, files and commands on your infrastructure. The runtime connects out to Botyard over HTTPS and WSS and listens on no port, so it needs no Service, Ingress or inbound firewall rule.

> **Status: pre-release.** Nothing has been published to the Terraform Registry yet. Workload identity, the default enrollment method, needs a chart newer than 2.0.335 and a Botyard provider release with `botyard_bot_workload_identity` ([provider PR #73](https://github.com/Botyard-AI/terraform-provider-botyard/pull/73)). Neither has been released yet: the Registry's latest provider is 0.9.0. Until then the module declares the Botyard provider with no version constraint, and a lower bound is added before the first tag. Token enrollment works today on chart 2.0.335.

## Usage

```hcl
module "runtime" {
  source = "Botyard-AI/selfhosted/botyard"
  # version = "..." (once published)

  chart_version   = "2.0.336"
  bot_slug        = botyard_bot.this.slug
  oidc_issuer_url = data.aws_eks_cluster.this.identity[0].oidc[0].issuer

  host_policy = {
    service_owner = "native"
    enabled       = ["read", "write", "patch", "exec", "process_status", "process_cancel"]
    root          = "/var/lib/botyard/workspaces"
  }

  network_policy = { enabled = true }
}
```

[`examples/eks`](examples/eks) is a complete configuration for an existing EKS cluster. It creates the bot (`botyard_bot`, self-hosted and Botyard-native, with the host policy it requests), registers its workload identity, and installs the runtime with this module.

The module uses the `helm`, `kubernetes` and `botyard` providers. It does not manage the bot itself: pass the slug of a bot you manage elsewhere. In workload-identity mode it registers the runtime's identity on that bot with `botyard_bot_workload_identity` and installs the chart after the registration, so the bot's ID comes from Botyard rather than from an input.

- The identity resource has `create_before_destroy` set. A change to the namespace, service account, issuer or audience replaces it, and the new identity is registered before the old one is removed, so the runtime is never left without one. Terraform does not let a caller set `lifecycle` on a module's resources, which is why the module sets it.
- Configure the Botyard provider with a **user's Owner** API key. Botyard refuses bot keys for workload identities.
- In token mode the module creates no Botyard resources. The Botyard provider still has to be configured, though: today it refuses to start without `BOTYARD_API_KEY` and `BOTYARD_ORG_ID` (or `api_key` and `org_id`), even when no Botyard resource is planned.

## Enrollment

| | `workload_identity` (default) | `token` |
| --- | --- | --- |
| Credential | The pod's projected service-account token (audience `botyard`, 10-minute lifetime, rotated by the kubelet) | A single-use enrollment token, minted on the bot's page |
| Secret material | None | The token (spent on first start), then a device key on the state volume |
| What you register | Nothing; the module registers the identity with `botyard_bot_workload_identity` | Nothing; the runtime enrolls itself |
| Inputs | `bot_slug`, `oidc_issuer_url` | `enrollment_token` (sensitive) or `enrollment_token_secret_name` |
| Chart | Newer than 2.0.335 | Any |
| Privilege modes | `locked`, `sudo` | All |

A bot uses one method or the other, never both. Botyard refuses to register a workload identity on a bot that has an enrolled device.

**Workload identity** works as follows:

- The subject is `system:serviceaccount:<namespace>:<service account>`. The module pins the service account name to `release_name` unless you set `service_account_name`, so renaming either changes the identity.
- The cluster's OIDC issuer must be publicly reachable. EKS, GKE and AKS issuers are, even for private clusters.
- Botyard compares the issuer exactly, so pass it through unchanged.
- The audience must not be one your API server (`--api-audiences`) or another service accepts. The module refuses the well-known ones.
- Charts up to and including 2.0.335 ignore the workload-identity values, so the pod would start but never enroll. The module refuses that combination at plan time.

**Token enrollment** works as follows:

- Prefer `enrollment_token_secret_name`: a Secret you create outside Terraform, for example from an external secret store.
- `enrollment_token` is accepted and marked sensitive, and the module keeps it out of the Helm release. It still lands in Terraform state, though.
- The token is spent on first start. After that, the state volume is the device: if you delete the PVC, you revoke the device in Botyard and enroll again.

## Privilege modes

| `privilege` | Image | Pod Security level | Notes |
| --- | --- | --- | --- |
| `locked` (default) | `runtime-selfhosted` | `restricted` | No sudo, read-only root filesystem |
| `sudo` | `runtime-selfhosted-sudo` | `baseline` | Sudo inside the container, uid 10001. System changes last until the container restarts |
| `privileged` | `runtime-selfhosted-sudo` | `privileged` | System changes persist on the volume. Needs `runtime_class_name` (for example Kata) or `dedicated_nodes = true`. No workload identity yet |

With `create_namespace = true` (the default), the module labels the namespace with the matching `pod-security.kubernetes.io/{enforce,audit,warn}` level. If you bring your own namespace, it must allow that level.

In `sudo` and `privileged` modes the bot is root on its pod. Choose them only for bots you would trust with root there.

## Host policy

`host_policy` is the **machine's ceiling**: the most the bot may do on this pod. The bot's own `native_config.host_policy` in Botyard is what it **requests**, and the runtime enforces the intersection of the two. Leaving `host_policy` null disables every host tool.

- `root` is required whenever anything is enabled. It must be a canonical path on the state volume (`/var/lib/botyard/...`) or under `/tmp/`, never in or above the daemon's state directory `/var/lib/botyard/state`, which holds the device key.
- `root` bounds the file tools only. `exec` runs as the same user and can read the whole volume.
- `sudo_exec` and `allow_sudo` need `privilege = "sudo"` or `"privileged"`. The module warns if you set them on `locked`.
- With `host_tool_audit = true` (the default), every host-tool call writes one JSON line to the pod's stdout, starting with `{"botyard_audit":"host_tool"`. Route these lines to your log pipeline.

## Network egress

The runtime makes only outbound connections, all HTTPS on TCP 443, plus DNS. The `egress_checklist` and `egress_hosts` outputs list them for your firewall or proxy allowlist:

| Destination | Used for |
| --- | --- |
| `api.botyard.io` | Enrollment and session setup |
| `runtime.botyard.io` | The runtime's live connection (WSS): chat, tools, model calls and secret leases |
| `hel1.your-objectstorage.com`, `botyard-api.hel1.your-objectstorage.com` | File transfers through presigned object-storage URLs |
| `ghcr.io` | Pulling the chart and images (by the cluster), unless you mirror them |

The proxy and network settings work as follows:

- **Proxy.** `proxy_url` takes a credential-less HTTP CONNECT proxy (`http://HOST[:PORT]`). The runtime accepts nothing else. For a proxy that needs credentials, put the URL in a Secret and use `proxy_existing_secret`. `no_proxy` must not cover `botyard.io` when direct egress is blocked.
- **TLS inspection.** If your proxy inspects TLS, give its CA with `extra_ca_bundle_pem` or `extra_ca_bundle_existing`. The CA is added to the built-in roots.
- **NetworkPolicy.** `network_policy.enabled` adds an egress-only NetworkPolicy that allows DNS and TCP 443, plus `extra_egress_ports` such as your proxy's port. It allows no ingress. It filters by IP, not hostname, and only works where the CNI enforces NetworkPolicy. On EKS, turn on network policy in the VPC CNI.

## Verifying the chart and images

Every runtime release publishes both images and the chart at the same version, signed with keyless cosign from Botyard's release workflow. Verify them before you pin a version or a digest:

```sh
IDENTITY='^https://github\.com/Botyard-AI/botyard/\.github/workflows/release-runtime-selfhosted\.yml@refs/tags/v[0-9]+\.[0-9]+\.[0-9]+$'
ISSUER=https://token.actions.githubusercontent.com

# Chart
cosign verify ghcr.io/botyard-ai/charts/botyard-runtime-selfhosted:<X.Y.Z> \
  --certificate-identity-regexp "$IDENTITY" --certificate-oidc-issuer "$ISSUER"

# Image, by the digest you will pin (for example from `crane digest ghcr.io/botyard-ai/runtime-selfhosted:<X.Y.Z>`)
cosign verify ghcr.io/botyard-ai/runtime-selfhosted@sha256:<digest> \
  --certificate-identity-regexp "$IDENTITY" --certificate-oidc-issuer "$ISSUER"
cosign verify-attestation --type spdxjson ghcr.io/botyard-ai/runtime-selfhosted@sha256:<digest> \
  --certificate-identity-regexp "$IDENTITY" --certificate-oidc-issuer "$ISSUER"

# privilege = "sudo" or "privileged" runs the sudo image: verify ghcr.io/botyard-ai/runtime-selfhosted-sudo the same way.
```

Then pin the verified digest with `image = { digest = "sha256:..." }`. The digest applies to whichever image your privilege mode runs.

If you mirror the chart and images into your own registry (for example ECR), copy the signatures with `cosign copy`. Then set `chart_repository`, `image.repository` (and `image.sudo_repository`) and `image_pull_secrets`.

## What this replaces

Botyard's own EKS dogfood stack installs the runtime by hand. Here is how each manual step maps to the module:

| Manual step | With this module |
| --- | --- |
| `kubectl create namespace botyard` | `create_namespace`, with Pod Security labels for the privilege mode |
| Mint an enrollment token, then pipe it into `kubectl create secret generic botyard-enrollment` | No token with workload identity; or `enrollment_token` / `enrollment_token_secret_name` |
| `helm install … --version X.Y.Z --set enrollment.existingSecret=… --set image.digest=… --set networkPolicy.enabled=true` | `helm_release`, with typed, validated inputs |
| Check the subject `helm install` prints and register it on the bot | Registered by the module with `botyard_bot_workload_identity`; see the `workload_identity` output |
| `kubectl logs` and `kubectl get pvc` checks | The `status_commands` output |

The cluster itself, its EBS encryption-by-default and its storage classes stay with you. The module installs into an existing cluster.

## Operations

- **State volume.** The PVC (`state_volume_claim_name`) is not deleted by `terraform destroy`: StatefulSet claims outlive the release. In token mode the PVC *is* the device. Delete it on purpose, and revoke the device in Botyard when you do.
- **Upgrades.** Change `chart_version` (and `image.digest`). A change to the host policy rolls the pod.
- **Readiness.** The chart sets no probes, so Ready means the container started. `connected to the Botyard runtime gateway` in the pod log means the bot is up. `helm_wait` defaults to `false` for that reason.

<!-- BEGIN_TF_DOCS -->
### Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.9.0 |
| <a name="requirement_helm"></a> [helm](#requirement\_helm) | >= 3.0.0, < 4.0.0 |
| <a name="requirement_kubernetes"></a> [kubernetes](#requirement\_kubernetes) | >= 2.36.0, < 4.0.0 |

### Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_botyard"></a> [botyard](#provider\_botyard) | n/a |
| <a name="provider_helm"></a> [helm](#provider\_helm) | >= 3.0.0, < 4.0.0 |
| <a name="provider_kubernetes"></a> [kubernetes](#provider\_kubernetes) | >= 2.36.0, < 4.0.0 |

### Modules

No modules.

### Resources

| Name | Type |
| ---- | ---- |
| [botyard_bot_workload_identity.this](https://registry.terraform.io/providers/botyard-ai/botyard/latest/docs/resources/bot_workload_identity) | resource |
| [helm_release.this](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [kubernetes_config_map_v1.extra_ca](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/config_map_v1) | resource |
| [kubernetes_namespace_v1.this](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/namespace_v1) | resource |
| [kubernetes_secret_v1.enrollment](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/secret_v1) | resource |

### Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_chart_version"></a> [chart\_version](#input\_chart\_version) | Exact version of the `botyard-runtime-selfhosted` chart to install, for example `2.0.335`. Every runtime release publishes the chart and both images at the same version. Verify it with cosign before you pin it (see the README). Workload identity needs a chart newer than 2.0.335. | `string` | n/a | yes |
| <a name="input_affinity"></a> [affinity](#input\_affinity) | Pod affinity, passed to the chart verbatim in Kubernetes field names (for example `{ nodeAffinity = { ... } }`). | `any` | `{}` | no |
| <a name="input_bot_slug"></a> [bot\_slug](#input\_bot\_slug) | Slug of the self-hosted Botyard-native bot (for example `botyard_bot.this.slug`). Required with workload identity: the module registers the runtime's service account on this bot with `botyard_bot_workload_identity`. Not used with token enrollment. | `string` | `null` | no |
| <a name="input_chart_repository"></a> [chart\_repository](#input\_chart\_repository) | Helm repository that serves the chart. The default is Botyard's public OCI registry on GHCR. Point it at a mirror (for example ECR) after copying the chart and its cosign signature there. | `string` | `"oci://ghcr.io/botyard-ai/charts"` | no |
| <a name="input_create_namespace"></a> [create\_namespace](#input\_create\_namespace) | Create the namespace. When false, the namespace must already exist and its Pod Security admission level must allow the chosen `privilege` mode (restricted, baseline or privileged). | `bool` | `true` | no |
| <a name="input_dedicated_nodes"></a> [dedicated\_nodes](#input\_dedicated\_nodes) | Acknowledge that `node_selector`, `tolerations` and `affinity` pin the pod to nodes that run nothing else. Required for `privilege = "privileged"` without `runtime_class_name`. | `bool` | `false` | no |
| <a name="input_device_label"></a> [device\_label](#input\_device\_label) | How the device appears in Botyard, with `enrollment_method = "token"`. Defaults to the pod name. | `string` | `null` | no |
| <a name="input_enrollment_method"></a> [enrollment\_method](#input\_enrollment\_method) | How the runtime authenticates as the bot:<br/>- `workload_identity` (default): with the pod's projected Kubernetes service-account token. Nothing secret is minted or stored. The module registers the runtime's service account on the bot with `botyard_bot_workload_identity`, so the Botyard provider must be configured with a user's Owner key. Needs `bot_slug`, `oidc_issuer_url` (the cluster's OIDC issuer, which must be public; EKS, GKE and AKS issuers are public even for private clusters) and a chart newer than 2.0.335.<br/>- `token`: with a single-use enrollment token, from `enrollment_token` or an existing Secret (`enrollment_token_secret_name`). The token is spent on first start and the device key then lives on the state volume.<br/>A bot uses one or the other, never both: Botyard refuses a workload identity on a bot that has an enrolled device. | `string` | `"workload_identity"` | no |
| <a name="input_enrollment_token"></a> [enrollment\_token](#input\_enrollment\_token) | Single-use enrollment token, for `enrollment_method = "token"`. The module stores it in a Kubernetes Secret, not in the Helm release. It is spent on first start and inert afterwards, but it is still kept in Terraform state: prefer `enrollment_token_secret_name` with a Secret created outside Terraform (for example by an external secret store). | `string` | `null` | no |
| <a name="input_enrollment_token_secret_key"></a> [enrollment\_token\_secret\_key](#input\_enrollment\_token\_secret\_key) | Key inside `enrollment_token_secret_name` that holds the token. | `string` | `"token"` | no |
| <a name="input_enrollment_token_secret_name"></a> [enrollment\_token\_secret\_name](#input\_enrollment\_token\_secret\_name) | Name of an existing Secret in the namespace that holds the enrollment token, for `enrollment_method = "token"`. Mutually exclusive with `enrollment_token`. | `string` | `null` | no |
| <a name="input_extra_ca_bundle_existing"></a> [extra\_ca\_bundle\_existing](#input\_extra\_ca\_bundle\_existing) | An existing ConfigMap or Secret in the namespace that holds the extra CA bundle, instead of `extra_ca_bundle_pem`. | <pre>object({<br/>    kind = string<br/>    name = string<br/>    key  = optional(string, "ca.pem")<br/>  })</pre> | `null` | no |
| <a name="input_extra_ca_bundle_pem"></a> [extra\_ca\_bundle\_pem](#input\_extra\_ca\_bundle\_pem) | PEM bundle of extra trust anchors, added to the built-in roots (for example a TLS-inspecting corporate proxy's CA). The module stores it in a ConfigMap named `<release_name>-extra-ca`. A bundle the runtime cannot parse stops it from starting. | `string` | `null` | no |
| <a name="input_extra_env"></a> [extra\_env](#input\_extra\_env) | Extra non-secret environment variables. Variables the chart or this module own (for example `BOTYARD_HOST_POLICY`, `HTTPS_PROXY`, `BOTYARD_EXTRA_CA_BUNDLE`, `BOTYARD_HOST_TOOL_AUDIT`) are refused: use the dedicated input. | <pre>list(object({<br/>    name  = string<br/>    value = string<br/>  }))</pre> | `[]` | no |
| <a name="input_extra_values"></a> [extra\_values](#input\_extra\_values) | Escape hatch for chart keys this module does not model, such as keys a newer chart adds. Keys the module sets itself (every key in the chart's values today except `nameOverride`) are refused at plan time: use the dedicated input. | `any` | `{}` | no |
| <a name="input_helm_timeout"></a> [helm\_timeout](#input\_helm\_timeout) | Seconds Helm waits for the release operation. | `number` | `300` | no |
| <a name="input_helm_wait"></a> [helm\_wait](#input\_helm\_wait) | Wait for the pod to become Ready before marking the release successful. The chart sets no probes, so Ready means the container started, not that the bot connected to Botyard; follow the pod's log for `connected to the Botyard runtime gateway`. | `bool` | `false` | no |
| <a name="input_host_policy"></a> [host\_policy](#input\_host\_policy) | The machine's local host-capability policy (`BOTYARD_HOST_POLICY`): the ceiling for what the bot may do on this pod. The effective policy is what Botyard requests (`botyard_bot.native_config.host_policy`) intersected with this. Null disables every host tool, which is the daemon's default.<br/>- `enabled`: daemon operations (`read`, `write`, `patch`, `exec`, `process_status`, `process_cancel`, `sudo_exec`, `service_*`). Empty means none.<br/>- `root`: the file tools' root. Required when anything is enabled. Must be a canonical path on the state volume (`/var/lib/botyard/...`) or under `/tmp/`, and never in or above the daemon state directory `/var/lib/botyard/state`. The chart creates it. It bounds the file tools only; `exec` runs as the same uid and can read the state directory.<br/>- `service_owner`, `allow_sudo`, `sudo_executables`, `child_oom_score_adj`: as in the daemon's policy format.<br/>- `browser`: the daemon's browser block, passed through verbatim in the daemon's JSON field names.<br/>Changing it rolls the pod. | <pre>object({<br/>    enabled             = optional(set(string), [])<br/>    root                = optional(string)<br/>    service_owner       = optional(string)<br/>    allow_sudo          = optional(bool)<br/>    sudo_executables    = optional(set(string))<br/>    child_oom_score_adj = optional(number)<br/>    browser             = optional(any)<br/>  })</pre> | `null` | no |
| <a name="input_host_policy_config_map"></a> [host\_policy\_config\_map](#input\_host\_policy\_config\_map) | An existing ConfigMap that holds the host policy JSON, instead of `host_policy`. The chart cannot read it, so its `root` directory must already exist on the volume. | <pre>object({<br/>    name = string<br/>    key  = optional(string, "policy.json")<br/>  })</pre> | `null` | no |
| <a name="input_host_tool_audit"></a> [host\_tool\_audit](#input\_host\_tool\_audit) | Write one JSON audit line per host-tool call to stdout (`BOTYARD_HOST_TOOL_AUDIT`). Lines start with `{"botyard_audit":"host_tool"`; route them to your log pipeline. | `bool` | `true` | no |
| <a name="input_image"></a> [image](#input\_image) | Runtime image overrides. All optional:<br/>- `digest`: pull by digest (`sha256:...`). Recommended, together with `cosign verify`. It pins whichever repository the privilege mode selects, so take the digest of that image (`runtime-selfhosted` for locked, `runtime-selfhosted-sudo` for sudo and privileged).<br/>- `tag`: defaults to the chart's appVersion. Ignored when `digest` is set.<br/>- `repository` / `sudo_repository`: the locked and the sudo image, for a mirror.<br/>- `pull_policy`: defaults to `IfNotPresent`. | <pre>object({<br/>    digest          = optional(string)<br/>    tag             = optional(string)<br/>    repository      = optional(string)<br/>    sudo_repository = optional(string)<br/>    pull_policy     = optional(string, "IfNotPresent")<br/>  })</pre> | `{}` | no |
| <a name="input_image_pull_secrets"></a> [image\_pull\_secrets](#input\_image\_pull\_secrets) | Names of existing image pull Secrets in the namespace, for a private mirror. The public GHCR images need none. | `list(string)` | `[]` | no |
| <a name="input_namespace"></a> [namespace](#input\_namespace) | Kubernetes namespace for the runtime. Run one bot per namespace or give each release its own `release_name`. | `string` | `"botyard"` | no |
| <a name="input_namespace_labels"></a> [namespace\_labels](#input\_namespace\_labels) | Extra labels for the namespace when `create_namespace` is true. The module sets the `pod-security.kubernetes.io/*` labels itself when `namespace_pod_security_labels` is true. | `map(string)` | `{}` | no |
| <a name="input_namespace_pod_security_labels"></a> [namespace\_pod\_security\_labels](#input\_namespace\_pod\_security\_labels) | Label the created namespace with the Pod Security admission level the `privilege` mode needs (`enforce`, `audit` and `warn`): `restricted` for locked, `baseline` for sudo, `privileged` for privileged. | `bool` | `true` | no |
| <a name="input_network_policy"></a> [network\_policy](#input\_network\_policy) | Egress-only NetworkPolicy: DNS plus TCP 443 (to `egress_cidrs`, or anywhere when empty), plus `extra_egress_ports` such as your proxy's port. It allows no ingress. It filters by IP, not hostname, and only works if your CNI enforces NetworkPolicy (on EKS, enable it in the VPC CNI). | <pre>object({<br/>    enabled      = optional(bool, false)<br/>    egress_cidrs = optional(list(string), [])<br/>    extra_egress_ports = optional(list(object({<br/>      port     = number<br/>      protocol = optional(string, "TCP")<br/>    })), [])<br/>  })</pre> | `{}` | no |
| <a name="input_no_proxy"></a> [no\_proxy](#input\_no\_proxy) | `NO_PROXY`: comma-separated domains, `.suffix`es, IPs, CIDRs or `*`, dialled directly. Must not cover `botyard.io` when direct egress is blocked. | `string` | `""` | no |
| <a name="input_node_selector"></a> [node\_selector](#input\_node\_selector) | Node labels the pod must run on. | `map(string)` | `{}` | no |
| <a name="input_oidc_issuer_url"></a> [oidc\_issuer\_url](#input\_oidc\_issuer\_url) | The cluster's OIDC issuer URL, registered unchanged as the identity's `issuer`. Required with workload identity. On EKS: `data.aws_eks_cluster.this.identity[0].oidc[0].issuer`. Botyard compares it exactly against the token's `iss` claim, so do not add or strip a trailing slash. Not used by the chart. | `string` | `null` | no |
| <a name="input_pod_annotations"></a> [pod\_annotations](#input\_pod\_annotations) | Extra pod annotations. | `map(string)` | `{}` | no |
| <a name="input_pod_labels"></a> [pod\_labels](#input\_pod\_labels) | Extra pod labels. The chart refuses keys it sets itself (`app.kubernetes.io/*`, `helm.sh/chart`). | `map(string)` | `{}` | no |
| <a name="input_priority_class_name"></a> [priority\_class\_name](#input\_priority\_class\_name) | PriorityClass for the pod. | `string` | `null` | no |
| <a name="input_privilege"></a> [privilege](#input\_privilege) | How much the bot may do on its own machine:<br/>- `locked` (default): no sudo, read-only root filesystem, Pod Security `restricted`.<br/>- `sudo`: the sudo image as uid 10001 with privilege escalation; system changes last until the container restarts. Pod Security `baseline`.<br/>- `privileged`: a privileged container whose system changes persist on the volume. Pod Security `privileged`. Needs `runtime_class_name` (for example Kata) or `dedicated_nodes = true`, and cannot be combined with workload identity yet.<br/><br/>In sudo and privileged modes the bot is root on its pod. Choose them only for bots you would trust with root there. | `string` | `"locked"` | no |
| <a name="input_proxy_existing_secret"></a> [proxy\_existing\_secret](#input\_proxy\_existing\_secret) | An existing Secret holding the proxy URL (`HTTPS_PROXY`), for proxies that need credentials. Neither Terraform nor the chart can check its value: a bad URL shows up as a crashlooping pod whose log names `HTTPS_PROXY`. | <pre>object({<br/>    name = string<br/>    key  = optional(string, "HTTPS_PROXY")<br/>  })</pre> | `null` | no |
| <a name="input_proxy_url"></a> [proxy\_url](#input\_proxy\_url) | Credential-less HTTP CONNECT proxy, `http://HOST[:PORT]`, for example `http://proxy.corp.example:3128`. botyardd accepts only `http://` proxies. For a proxy that needs credentials use `proxy_existing_secret`. | `string` | `null` | no |
| <a name="input_release_name"></a> [release\_name](#input\_release\_name) | Helm release name. Also the name of the StatefulSet, its service account (unless `service_account_name` is set) and the prefix of every object the chart creates: the module sets the chart's `fullnameOverride` to it, so names never depend on the chart's naming rules. Changing it after enrollment changes the workload-identity subject, or orphans the enrolled volume in token mode. | `string` | `"botyard-runtime"` | no |
| <a name="input_resources"></a> [resources](#input\_resources) | Container resources, in Kubernetes form. | <pre>object({<br/>    requests = optional(map(string), {})<br/>    limits   = optional(map(string), {})<br/>  })</pre> | <pre>{<br/>  "limits": {<br/>    "memory": "2Gi"<br/>  },<br/>  "requests": {<br/>    "cpu": "250m",<br/>    "memory": "512Mi"<br/>  }<br/>}</pre> | no |
| <a name="input_runtime_class_name"></a> [runtime\_class\_name](#input\_runtime\_class\_name) | RuntimeClass for the pod, for example a Kata Containers class that gives the pod its own kernel. Null uses the cluster default. | `string` | `null` | no |
| <a name="input_service_account_annotations"></a> [service\_account\_annotations](#input\_service\_account\_annotations) | Annotations for the runtime's ServiceAccount. | `map(string)` | `{}` | no |
| <a name="input_service_account_name"></a> [service\_account\_name](#input\_service\_account\_name) | Name of the dedicated ServiceAccount the chart creates for the runtime. Defaults to `release_name`. With workload identity Botyard trusts this account, so keep every other workload off it. Renaming it changes the workload-identity subject. | `string` | `null` | no |
| <a name="input_state_volume_annotations"></a> [state\_volume\_annotations](#input\_state\_volume\_annotations) | Annotations for the state volume's PVC. | `map(string)` | `{}` | no |
| <a name="input_state_volume_existing_claim"></a> [state\_volume\_existing\_claim](#input\_state\_volume\_existing\_claim) | Existing ReadWriteOnce PVC to use instead of creating one, for example to restore a device after re-creating the release. | `string` | `null` | no |
| <a name="input_state_volume_mode"></a> [state\_volume\_mode](#input\_state\_volume\_mode) | `Filesystem` (default) or `Block`. Block requires `privilege = "privileged"`; it is the Kata path. It cannot change on an existing claim. | `string` | `"Filesystem"` | no |
| <a name="input_state_volume_size"></a> [state\_volume\_size](#input\_state\_volume\_size) | Size of the state volume (`/var/lib/botyard`): the bot's home and daemon state, and in token mode the device key. | `string` | `"10Gi"` | no |
| <a name="input_state_volume_storage_class"></a> [state\_volume\_storage\_class](#input\_state\_volume\_storage\_class) | StorageClass of the state volume. Null uses the cluster default. Use an encrypted class: in token mode the volume holds the device key. | `string` | `null` | no |
| <a name="input_termination_grace_period_seconds"></a> [termination\_grace\_period\_seconds](#input\_termination\_grace\_period\_seconds) | Seconds botyardd gets to finish in-flight work after SIGTERM. | `number` | `60` | no |
| <a name="input_tmp_size_limit"></a> [tmp\_size\_limit](#input\_tmp\_size\_limit) | Size limit of the `/tmp` scratch volume (locked and sudo modes). | `string` | `"1Gi"` | no |
| <a name="input_tolerations"></a> [tolerations](#input\_tolerations) | Pod tolerations, in Kubernetes field names (`key`, `operator`, `value`, `effect`, `tolerationSeconds`). | <pre>list(object({<br/>    key               = optional(string)<br/>    operator          = optional(string)<br/>    value             = optional(string)<br/>    effect            = optional(string)<br/>    tolerationSeconds = optional(number)<br/>  }))</pre> | `[]` | no |
| <a name="input_workload_identity_audience"></a> [workload\_identity\_audience](#input\_workload\_identity\_audience) | Audience of the projected token, which must equal the audience registered on the bot. It must not be an audience your Kubernetes API server (`--api-audiences`) or any other service accepts: a token with an accepted audience is a credential there. | `string` | `"botyard"` | no |

### Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_bot_id"></a> [bot\_id](#output\_bot\_id) | The bot's id, as the registered identity reports it and the chart receives it. Null in token mode. |
| <a name="output_chart_values"></a> [chart\_values](#output\_chart\_values) | The chart values the module sets, as YAML (without `extra_values`). Holds no secret: the enrollment token is never a Helm value. Useful to reproduce the render: `terraform output -raw chart_values | helm template <release> <chart> -f -`. |
| <a name="output_chart_version"></a> [chart\_version](#output\_chart\_version) | Installed chart version. |
| <a name="output_egress_checklist"></a> [egress\_checklist](#output\_egress\_checklist) | Outbound destinations the runtime needs, for firewall and proxy allowlists. All are HTTPS on TCP 443; DNS is needed too. `ghcr.io` is listed only when the chart or an image is pulled from it. |
| <a name="output_egress_hosts"></a> [egress\_hosts](#output\_egress\_hosts) | Hostnames from `egress_checklist`, for allowlists that take a plain list. |
| <a name="output_enrollment_method"></a> [enrollment\_method](#output\_enrollment\_method) | How the runtime enrolls: `workload_identity` or `token`. |
| <a name="output_namespace"></a> [namespace](#output\_namespace) | Namespace the runtime runs in. |
| <a name="output_pod_name"></a> [pod\_name](#output\_pod\_name) | Name of the runtime's pod. A bot runs as exactly one replica. |
| <a name="output_release_name"></a> [release\_name](#output\_release\_name) | Helm release name. |
| <a name="output_service_account_name"></a> [service\_account\_name](#output\_service\_account\_name) | ServiceAccount the runtime runs as. With workload identity Botyard trusts it, so no other workload may use it. |
| <a name="output_state_volume_claim_name"></a> [state\_volume\_claim\_name](#output\_state\_volume\_claim\_name) | PVC that holds the bot's state (and in token mode its device key). Back it up; deleting it loses the device. |
| <a name="output_statefulset_name"></a> [statefulset\_name](#output\_statefulset\_name) | Name of the runtime's StatefulSet. |
| <a name="output_status_commands"></a> [status\_commands](#output\_status\_commands) | kubectl commands to check the runtime after apply. |
| <a name="output_workload_identity"></a> [workload\_identity](#output\_workload\_identity) | With workload identity: the `issuer`, `subject` and `audience` the module registered on the bot, which the pod's projected token presents. Null in token mode. |
| <a name="output_workload_identity_id"></a> [workload\_identity\_id](#output\_workload\_identity\_id) | Id of the registered `botyard_bot_workload_identity`. Null in token mode. |
<!-- END_TF_DOCS -->

## License

[MPL-2.0](LICENSE)
