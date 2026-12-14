output "release_name" {
  description = "Helm release name."
  value       = helm_release.this.name
}

output "namespace" {
  description = "Namespace the runtime runs in."
  value       = local.namespace
}

output "chart_version" {
  description = "Installed chart version."
  value       = helm_release.this.version
}

output "statefulset_name" {
  description = "Name of the runtime's StatefulSet."
  value       = local.statefulset_name
}

output "pod_name" {
  description = "Name of the runtime's pod. A bot runs as exactly one replica."
  value       = local.pod_name
}

output "state_volume_claim_name" {
  description = "PVC that holds the bot's state (and in token mode its device key). Back it up; deleting it loses the device."
  value       = local.state_volume_claim
}

output "service_account_name" {
  description = "ServiceAccount the runtime runs as. With workload identity Botyard trusts it, so no other workload may use it."
  value       = local.service_account_name
}

output "enrollment_method" {
  description = "How the runtime enrolls: `workload_identity` or `token`."
  value       = var.enrollment_method
}

output "chart_values" {
  description = "The chart values the module sets, as YAML (without `extra_values`). Holds no secret: the enrollment token is never a Helm value. Useful to reproduce the render: `terraform output -raw chart_values | helm template <release> <chart> -f -`."
  value       = yamlencode(local.values)
}

output "workload_identity" {
  description = "With workload identity: the `issuer`, `subject` and `audience` the module registered on the bot, which the pod's projected token presents. Null in token mode."
  value       = local.workload_identity ? local.workload_identity_tuple : null
}

output "workload_identity_id" {
  description = "Id of the registered `botyard_bot_workload_identity`. Null in token mode."
  value       = local.workload_identity ? botyard_bot_workload_identity.this[0].id : null
}

output "bot_id" {
  description = "The bot's id, as the registered identity reports it and the chart receives it. Null in token mode."
  value       = local.workload_identity ? botyard_bot_workload_identity.this[0].bot_id : null
}

output "egress_checklist" {
  description = "Outbound destinations the runtime needs, for firewall and proxy allowlists. All are HTTPS on TCP 443; DNS is needed too. `ghcr.io` is listed only when the chart or an image is pulled from it."
  value       = local.egress_checklist
}

output "egress_hosts" {
  description = "Hostnames from `egress_checklist`, for allowlists that take a plain list."
  value       = [for e in local.egress_checklist : e.host]
}

output "status_commands" {
  description = "kubectl commands to check the runtime after apply."
  value = {
    status    = "kubectl -n ${local.namespace} exec ${local.pod_name} -- botyardd status"
    pod       = "kubectl -n ${local.namespace} get pod ${local.pod_name}"
    logs      = "kubectl -n ${local.namespace} logs -f ${local.pod_name}"
    events    = "kubectl -n ${local.namespace} get events --field-selector involvedObject.name=${local.pod_name}"
    audit     = "kubectl -n ${local.namespace} logs ${local.pod_name} | grep '^{\"botyard_audit\":\"host_tool\"'"
    volume    = "kubectl -n ${local.namespace} get pvc ${local.state_volume_claim}"
    connected = "kubectl -n ${local.namespace} logs ${local.pod_name} | grep 'connected to the Botyard runtime gateway'"
  }
}
