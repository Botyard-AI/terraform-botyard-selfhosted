# Changelog

All notable changes to this module are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the module uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). Module versions are
independent of chart versions: `chart_version` is always an input.

## [Unreleased]

### Added

- Root module that installs the `botyard-runtime-selfhosted` chart from
  `oci://ghcr.io/botyard-ai/charts` with `helm_release`, pinned to an exact
  chart version and optionally an image digest.
- Enrollment by workload identity (default). The module registers the
  runtime's identity on the bot (`bot_slug`) with
  `botyard_bot_workload_identity`, with `create_before_destroy`, and passes
  the bot's ID to the chart. Refused at plan time on charts up to 2.0.335,
  which do not support it.
- Enrollment-token fallback, from a sensitive input (stored in a module-owned
  Secret, never a Helm value) or an existing Secret.
- Privilege modes `locked`, `sudo` and `privileged`, with runtimeClass and node
  placement, and a namespace labelled with the matching Pod Security level.
- Typed host policy ceiling, validated like the chart (canonical root on the
  state volume, never the daemon state directory), and host-tool audit logging
  on by default.
- HTTP CONNECT proxy (URL or existing Secret), `NO_PROXY`, extra CA bundle (PEM
  or existing ConfigMap/Secret) and the chart's egress-only NetworkPolicy.
- State volume size, storage class, existing claim and volume mode.
- `workload_identity`, `workload_identity_id`, `bot_id`, `egress_checklist`,
  `egress_hosts`, `status_commands` and `chart_values` outputs.
- `examples/eks`: a self-hosted bot on an existing EKS cluster with its
  workload identity.
- Requires Botyard provider `>= 1.0.0, < 2.0.0`; 1.0.0 is the first release
  with `botyard_bot_workload_identity` and `native_config.host_policy`.
- CI: `terraform fmt`, `validate` (module and example), `tflint`,
  `terraform test` with mocked providers on the minimum and latest Terraform,
  `trivy config`, `terraform-docs` drift and `actionlint`.
